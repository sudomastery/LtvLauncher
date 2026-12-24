/*
 * FLauncher
 * Copyright (C) 2021  Étienne Fesser
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program.  If not, see <https://www.gnu.org/licenses/>.
 */

import 'dart:async';
import 'dart:io';
import 'dart:collection';
import 'package:collection/collection.dart' as collection;
import 'package:shared_preferences/shared_preferences.dart';
import 'settings_service.dart';

import 'package:drift/drift.dart';
import 'package:flauncher/database.dart';
import 'package:flauncher/flauncher_channel.dart';
import 'package:flutter/foundation.dart' hide Category;
import 'package:flutter/widgets.dart';

import '../models/app.dart';
import '../models/category.dart';

class AppsService extends ChangeNotifier {
  final FLauncherChannel _fLauncherChannel;
  final FLauncherDatabase _database;
  final SettingsService? _settingsService;

  bool _initialized = false;

  List<LauncherSection> _launcherSections = List.empty(growable: true);
  Map<String, App> _applications = Map();

  /// Apps that are installed but switched off (for example the Play Store from the Optimizations menu).
  /// They are not shown, but keep their sections, so they return to the same place.
  final Map<String, App> _unavailableApps = {};

  /// Apps the TV reported as gone since the launcher started, with the sections they were in. Android says the
  /// same of apps on a USB drive that is not mounted yet, so this puts them back once the drive is.
  final Map<String, App> _goneApps = {};

  // One future per app, also for "this app has no banner", so every card shares a single request. A card
  // reloads its image only when its future was replaced (see AppCard).
  final Map<String, Future<Uint8List>> _iconCache = {};
  final Map<String, Future<Uint8List>> _bannerCache = {};

  void _forgetImages(String packageName) {
    _iconCache.remove(packageName);
    _bannerCache.remove(packageName);
  }

  Map<int, Category> _categoriesById = Map();
  Map<String, Category>? _categoriesByNameCache;
  Category? _fallbackCategoryCache;

  void _invalidateCategoryCache() {
    _categoriesByNameCache = null;
    _fallbackCategoryCache = null;
  }

  // Cached SharedPreferences instance to avoid repeated disk I/O
  SharedPreferences? _prefs;
  Future<SharedPreferences> get _prefsAsync async {
    _prefs ??= await SharedPreferences.getInstance();
    return _prefs!;
  }

  bool get initialized => _initialized;

  String? _pendingReorderFocusPackage;
  int? _pendingReorderFocusCategoryId;
  int? _pendingReorderFocusIndex;
  String? get pendingReorderFocusPackage => _pendingReorderFocusPackage;
  int? get pendingReorderFocusCategoryId => _pendingReorderFocusCategoryId;
  int? get pendingReorderFocusIndex => _pendingReorderFocusIndex;
  void clearPendingReorderFocusPackage() {
    _pendingReorderFocusPackage = null;
    _pendingReorderFocusCategoryId = null;
    _pendingReorderFocusIndex = null;
  }

  void setPendingReorderFocus(String packageName, int categoryId, int index) {
    _pendingReorderFocusPackage = packageName;
    _pendingReorderFocusCategoryId = categoryId;
    _pendingReorderFocusIndex = index;
  }

  List<App> get applications => UnmodifiableListView(
      _applications.values.sortedBy((application) => application.name));

  List<LauncherSection> get launcherSections =>
      List.unmodifiable(_launcherSections);
  List<Category> get categories => _categoriesById.values
      .map((category) => category.unmodifiable())
      .toList(growable: false);
  SettingsService? get settingsService => _settingsService;

  AppsService(this._fLauncherChannel, this._database, [this._settingsService]) {
    _init();
  }

  Future<void> _init() async {
    await _refreshState(shouldNotifyListeners: false);
    if (_database.wasCreated) {
      await _initDefaultCategories();
    } else {
      await _ensureTvAppsSectionOrder();
    }
    await _decideOnboarding();

    _fLauncherChannel.addAppsChangedListener((event) async {
      String? changedPackageName;
      if (event.containsKey('packageName')) {
        changedPackageName = event['packageName'];
      } else if (event.containsKey('activityInfo')) {
        changedPackageName = event['activityInfo']['packageName'];
      }

      if (changedPackageName != null) {
        _forgetImages(changedPackageName);
      }

      switch (event["action"]) {
        case "PACKAGE_ADDED":
        case "PACKAGE_CHANGED":
          Map<dynamic, dynamic> applicationInfo = event['activityInfo'];
          await _database.persistApps([_buildAppCompanion(applicationInfo)]);

          App newApp = App.fromSystem(applicationInfo);
          App? existingApp = _knownApp(newApp.packageName);

          if (existingApp != null) {
            _updateExistingApp(existingApp, newApp);
          } else {
            _applications[newApp.packageName] = newApp;
            await _placeNewApp(newApp);
          }
          break;
        case "PACKAGES_AVAILABLE":
          List<dynamic> applicationsInfo = event["activitiesInfo"];
          await _database
              .persistApps((applicationsInfo).map(_buildAppCompanion));

          for (Map<dynamic, dynamic> applicationInfo in applicationsInfo) {
            App newApp = App.fromSystem(applicationInfo);
            App? existingApp = _knownApp(newApp.packageName);

            if (existingApp != null) {
              _updateExistingApp(existingApp, newApp);
            } else {
              _applications[newApp.packageName] = newApp;
              await _placeReturningApp(newApp);
            }
            _forgetImages(newApp.packageName);
          }
          break;
        case "PACKAGE_DISABLED":
          // Switched off, not uninstalled: take it off the screen and remember where it was.
          final disabledApp = _takeOffScreen(event['packageName']);
          if (disabledApp != null) {
            _unavailableApps[disabledApp.packageName] = disabledApp;
          }
          break;
        case "PACKAGE_REMOVED":
          String packageName = event['packageName'];
          await _database.deleteApps([packageName]);
          _unavailableApps.remove(packageName);
          _goneApps.remove(packageName);
          _takeOffScreen(packageName);
          break;
      }

      notifyListeners();
    });

    _initialized = true;
    notifyListeners();

    _preCacheFavoriteImages();
  }

  /// Gives an app the launcher did not know yet its section, unless the user wants to do that by hand.
  Future<void> _placeNewApp(App app) async {
    final shouldAutoAdd = _settingsService?.autoAddNewApps ?? true;
    if (shouldAutoAdd) {
      final targetCategory = _findTargetCategoryForNewApp(app.sideloaded);
      if (targetCategory != null) {
        await addToCategory(app, targetCategory, shouldNotifyListeners: false);
      }
    }
    await _seedDefaultFavorites(onlyPackage: app.packageName);
  }

  /// Puts an app whose storage was mounted after the launcher started back where it was.
  Future<void> _placeReturningApp(App app) async {
    final before = _goneApps.remove(app.packageName);
    if (before == null) return _placeNewApp(app);

    app.hidden = before.hidden;
    app.lastLaunchedAt = before.lastLaunchedAt;
    await _database.updateApp(
        app.packageName,
        AppsCompanion(
            hidden: Value(app.hidden),
            lastLaunchedAt: Value(app.lastLaunchedAt)));

    final orders = Map.of(before.categoryOrders)
      ..removeWhere((categoryId, _) => !_categoriesById.containsKey(categoryId));
    if (orders.isEmpty) {
      // In no section because the user took it out of all of them, or because its sections were deleted since.
      return before.categoryOrders.isEmpty ? null : _placeNewApp(app);
    }

    await _database.insertAppsCategories([
      for (final entry in orders.entries)
        AppsCategoriesCompanion.insert(
          categoryId: entry.key,
          appPackageName: app.packageName,
          order: entry.value,
        ),
    ]);
    app.categoryOrders = orders;
    if (app.hidden) return;
    for (final categoryId in orders.keys) {
      final category = _categoriesById[categoryId];
      if (category == null) continue;
      category.applications.add(app);
      sortCategory(category);
    }
  }

  /// Loads the pictures of the Favorites, the first thing on screen. Every other card asks for its own
  /// picture when it is built, so the start is not spent drawing apps nobody looks at.
  Future<void> _preCacheFavoriteImages() async {
    final favorites = _categoriesById.values
        .firstWhereOrNull((category) => category.name == 'Favorites');
    if (favorites == null) return;
    for (final app in List<App>.from(favorites.applications)) {
      if ((await getAppBanner(app.packageName)).isEmpty) {
        await getAppIcon(app.packageName);
      }
    }
  }

  /// The app as it was last known, also when it was switched off in the meantime.
  App? _knownApp(String packageName) =>
      _applications[packageName] ?? _unavailableApps.remove(packageName);

  /// Removes the app from the list and from every section on screen. The database is left alone.
  App? _takeOffScreen(String packageName) {
    final application = _applications.remove(packageName);
    if (application != null) {
      for (final categoryId in application.categoryOrders.keys) {
        _categoriesById[categoryId]?.applications.remove(application);
      }
    }
    return application;
  }

  void _updateExistingApp(App existingApp, App newApp) {
    newApp.hidden = existingApp.hidden;
    newApp.lastLaunchedAt = existingApp.lastLaunchedAt;
    newApp.categoryOrders = Map.from(existingApp.categoryOrders);
    newApp.action ??= existingApp.action;

    for (int categoryId in newApp.categoryOrders.keys) {
      final category = _categoriesById[categoryId];
      if (category != null) {
        final index = category.applications
            .indexWhere((app) => app.packageName == newApp.packageName);
        if (newApp.hidden) {
          if (index != -1) {
            category.applications.removeAt(index);
          }
        } else {
          if (index != -1) {
            category.applications[index] = newApp;
          } else {
            category.applications.add(newApp);
          }
          sortCategory(category);
        }
      }
    }
    _applications[newApp.packageName] = newApp;
  }

  AppsCompanion _buildAppCompanion(dynamic data) {
    String? version = data["version"];
    if (version == null) {
      version = "";
    }

    return AppsCompanion(
        packageName: Value(data["packageName"]),
        name: Value(data["name"]),
        version: Value(version),
        hidden: const Value.absent());
  }

  // ----- First-run onboarding: the user picks their most used apps -----

  static const String _onboardingPendingKey = "onboarding_pending";
  static const String _onboardingCompletedKey = "onboarding_completed";

  /// The fewest apps a new user has to choose (fewer if the TV simply has fewer apps to offer).
  static const int onboardingMinimumApps = 3;

  bool _onboardingActive = false;
  bool _onboardingIsRerun = false;

  /// True while the "pick your most used apps" screen should be shown.
  bool get onboardingActive => _onboardingActive;

  /// True when the screen was opened again from the settings (it can then be cancelled).
  bool get onboardingIsRerun => _onboardingIsRerun;

  /// A fresh install asks the user which apps to put on the home screen instead of filling it with
  /// everything. An install that already has its data skips the screen and keeps the default favorites.
  Future<void> _decideOnboarding() async {
    try {
      final prefs = await _prefsAsync;
      if (_database.wasCreated && prefs.getBool(_onboardingCompletedKey) != true) {
        await prefs.setBool(_onboardingPendingKey, true);
      }
      _onboardingActive = prefs.getBool(_onboardingPendingKey) == true;
    } catch (_) {
      _onboardingActive = false;
    }
    if (!_onboardingActive) {
      await _seedDefaultFavorites();
    }
  }

  /// Apps worth offering in the picker: real apps the user opens, not the TV's own system software.
  List<App> get onboardingChoices {
    bool isSystemSoftware(String packageName) =>
        packageName == 'android' ||
        packageName.startsWith('com.tcl.') ||
        (packageName.startsWith('com.android.') && packageName != 'com.android.vending') ||
        packageName.startsWith('com.leanbitlab.ltvL') || // this launcher, in any of its builds
        packageName.startsWith('com.google.android.tungsten') ||
        packageName.startsWith('com.google.android.apps.tv.launcherx');

    final choices = _applications.values
        .where((app) => !app.hidden && !isSystemSoftware(app.packageName))
        .toList();
    choices.sort((a, b) {
      if (a.sideloaded != b.sideloaded) return a.sideloaded ? 1 : -1; // TV apps first
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return choices;
  }

  /// What starts ticked in the picker: the current favorites when it is reopened, otherwise the
  /// well known streaming apps that are installed.
  List<App> get onboardingSuggestions {
    final choices = onboardingChoices;
    if (_onboardingIsRerun) {
      final favorites = _categoriesById.values.firstWhereOrNull((c) => c.name == 'Favorites');
      if (favorites != null) {
        final inFavorites = favorites.applications.map((a) => a.packageName).toList();
        return [for (final pkg in inFavorites) ...choices.where((a) => a.packageName == pkg)];
      }
    }
    return [
      for (final pkg in defaultFavoritePackages) ...choices.where((a) => a.packageName == pkg),
    ];
  }

  Future<void>? _onboardingCompletion;

  /// Saves the chosen apps, in the order given, as the Favorites row and ends the onboarding. Pressing Done
  /// again while that is going on changes nothing: two runs at once would add every app twice.
  Future<void> completeOnboarding(List<App> selected) =>
      _onboardingCompletion ??= _completeOnboarding(selected)
          .whenComplete(() => _onboardingCompletion = null);

  Future<void> _completeOnboarding(List<App> selected) async {
    final favorites = await getOrCreateFavoritesCategory();
    // Favorites the picker does not offer (such as the TV settings) could not be ticked, so they stay.
    final offered = onboardingChoices.map((app) => app.packageName).toSet();
    final chosen = selected.map((app) => app.packageName).toSet();
    final notOffered = favorites.applications
        .where((app) => !offered.contains(app.packageName) && !chosen.contains(app.packageName))
        .toList();
    for (final app in List<App>.from(favorites.applications)) {
      await removeFromCategory(app, favorites);
    }
    for (final app in [...selected, ...notOffered]) {
      await addToCategory(app, favorites, shouldNotifyListeners: false);
    }
    try {
      final prefs = await _prefsAsync;
      await prefs.setBool(_onboardingCompletedKey, true);
      await prefs.setBool(_onboardingPendingKey, false);
      // The user decided; do not bring the default favorites back later.
      await prefs.setStringList(_seededFavoritesKey, defaultFavoritePackages);
    } catch (_) {}
    _onboardingActive = false;
    _onboardingIsRerun = false;
    notifyListeners();
  }

  /// Opens the picker again (from the settings) to change the favorites.
  void restartOnboarding() {
    _onboardingActive = true;
    _onboardingIsRerun = true;
    notifyListeners();
  }

  /// Closes a picker that was opened again from the settings. The very first run cannot be skipped.
  void cancelOnboarding() {
    if (!_onboardingIsRerun) return;
    _onboardingActive = false;
    _onboardingIsRerun = false;
    notifyListeners();
  }

  /// Apps shown in Favorites by default, in this order, when they are installed. Apps that are not
  /// installed simply do not appear; they are added when they get installed later. Each package is
  /// seeded only once, so removing one from Favorites stays removed.
  static const List<String> defaultFavoritePackages = [
    "io.gh.reisxd.tizentube.cobalt", // TizenTube
    "com.plexapp.android", // Plex
    "com.amazon.amazonvideo.livingroom", // Prime Video
    "com.netflix.ninja", // Netflix
    "com.spotify.tv.android", // Spotify
    "tv.twitch.android.app", // Twitch
  ];

  static const String _seededFavoritesKey = "default_favorites_seeded_v1";

  Future<void> _seedDefaultFavorites({String? onlyPackage}) async {
    try {
      final prefs = await _prefsAsync;
      final seeded = (prefs.getStringList(_seededFavoritesKey) ?? <String>[]).toSet();
      var changed = false;
      for (final packageName in defaultFavoritePackages) {
        if (onlyPackage != null && packageName != onlyPackage) continue;
        if (seeded.contains(packageName)) continue;
        final app = _applications[packageName];
        if (app == null) continue; // not installed: nothing to show yet
        await addToFavorites(app);
        seeded.add(packageName);
        changed = true;
      }
      if (changed) {
        await prefs.setStringList(_seededFavoritesKey, seeded.toList());
      }
    } catch (_) {
      // Seeding favorites is a convenience; never let it break the launcher's startup.
    }
  }

  Future<void> _initDefaultCategories() {
    final tvApplications = _applications.values
        .where((application) => application.sideloaded == false);
    final nonTvApplications = _applications.values
        .where((application) => application.sideloaded == true);

    return _database.transaction(() async {
      // Favorites goes on top, like a typical TV home screen.
      await addCategory("Favorites", rowHeight: 90, shouldNotifyListeners: false);

      int tvCategoryId = await addCategory("TV Apps",
          type: CategoryType.grid, shouldNotifyListeners: false);
      if (tvApplications.isNotEmpty) {
        Category tvAppsCategory = _categoriesById[tvCategoryId]!;
        await addAllToCategory(tvApplications, tvAppsCategory,
            shouldNotifyListeners: false);
      }

      int nonTvCategoryId = await addCategory(
        "Non-TV Apps",
        shouldNotifyListeners: false,
      );
      if (nonTvApplications.isNotEmpty) {
        Category nonTvAppsCategory = _categoriesById[nonTvCategoryId]!;
        await addAllToCategory(nonTvApplications, nonTvAppsCategory,
            shouldNotifyListeners: false);
      }
    });
  }

  /// Ensures that "TV Apps" section is placed above "Non-TV Apps" section by default.
  /// This fixes existing installs where "Non-TV Apps" was previously created at order 0.
  Future<void> _ensureTvAppsSectionOrder() async {
    final prefs = await _prefsAsync;
    const migrationKey = "tv_apps_section_order_default_v1";
    if (prefs.getBool(migrationKey) == true) {
      return;
    }

    int tvAppsIndex = -1;
    int nonTvAppsIndex = -1;

    for (int i = 0; i < _launcherSections.length; i++) {
      final section = _launcherSections[i];
      if (section is Category) {
        final name = section.name.toLowerCase();
        if (name == "tv apps" || name == "tv applications") {
          tvAppsIndex = i;
        } else if (name == "non-tv apps" || name == "non-tv applications") {
          nonTvAppsIndex = i;
        }
      }
    }

    if (tvAppsIndex != -1 &&
        nonTvAppsIndex != -1 &&
        tvAppsIndex > nonTvAppsIndex) {
      final tvAppsSection = _launcherSections.removeAt(tvAppsIndex);
      _launcherSections.insert(nonTvAppsIndex, tvAppsSection);
      await persistSectionsOrder();
      notifyListeners();
    }

    await prefs.setBool(migrationKey, true);
  }

  Future<void> refreshState() {
    // Called after a backup was restored, which can bring other custom banners.
    _iconCache.clear();
    _bannerCache.clear();
    return _refreshState(shouldNotifyListeners: true);
  }

  Future<void> _refreshState({bool shouldNotifyListeners = true}) async {
    Future<List<App>> appsFromDatabaseFuture = _database.getApplications();
    Future<List<AppCategory>> appsCategoriesFuture =
        _database.getAppsCategories();
    Future<List<Category>> categoriesFuture = _database.getCategories();
    Future<List<LauncherSpacer>> spacersFuture = _database.getLauncherSpacers();
    List<Map<dynamic, dynamic>> appsFromSystem =
        await _fLauncherChannel.getApplications();
    if (appsFromSystem.isEmpty) {
      // A TV always has apps, so the listing failed (it can while the TV is still starting). Try once more.
      appsFromSystem = await _fLauncherChannel.getApplications();
    }
    Iterable<MapEntry<String, (Map, AppsCompanion)>> appEntries =
        appsFromSystem.map((appFromSystem) => new MapEntry(
            appFromSystem['packageName'],
            (appFromSystem, _buildAppCompanion(appFromSystem))));
    Map<String, (Map, AppsCompanion)> appsFromSystemByPackageName =
        Map.fromEntries(appEntries);

    List<App> appsFromDatabaseBefore = await appsFromDatabaseFuture;
    final Set<String> knownPackageNames =
        appsFromDatabaseBefore.map((a) => a.packageName).toSet();

    // Missing from the list is not the same as uninstalled: a switched off app is missing too, and must
    // keep its sections. Only what the TV confirms to be gone is deleted.
    final List<String> missingPackageNames = knownPackageNames
        .where((pkg) => !appsFromSystemByPackageName.containsKey(pkg))
        .toList();
    final Set<String>? stillInstalled = missingPackageNames.isEmpty
        ? const {}
        : await _fLauncherChannel.getInstalledPackages(missingPackageNames);
    final List<String> uninstalledPackageNames = stillInstalled == null
        ? const []
        : missingPackageNames.where((pkg) => !stillInstalled.contains(pkg)).toList();
    // Read before the apps are deleted, because that deletes their places too.
    final List<AppCategory> appsCategories = await appsCategoriesFuture;
    if (uninstalledPackageNames.isNotEmpty) {
      await _database.deleteApps(uninstalledPackageNames);
    }

    await _database.transaction(() async {
      await _database.persistApps(
          appsFromSystemByPackageName.values.map((record) => record.$2));
    });

    appsFromDatabaseFuture = _database.getApplications();

    await Future.wait([
      appsFromDatabaseFuture,
      categoriesFuture,
      spacersFuture
    ]);

    List<App> appsFromDatabase = await appsFromDatabaseFuture;
    List<Category> categories = await categoriesFuture;
    List<LauncherSpacer> spacers = await spacersFuture;

    _categoriesById = Map.fromEntries(
        categories.map((category) => MapEntry(category.id, category)));
    _invalidateCategoryCache();
    _applications = Map.fromEntries(appsFromDatabase
        .where((application) =>
            appsFromSystemByPackageName.containsKey(application.packageName))
        .map((application) => MapEntry(application.packageName, application)));
    final uninstalled = uninstalledPackageNames.toSet();
    _unavailableApps
      ..clear()
      ..addEntries(appsFromDatabase
          .where((application) =>
              !_applications.containsKey(application.packageName) &&
              !uninstalled.contains(application.packageName))
          .map((application) => MapEntry(application.packageName, application)));
    // Not cleared first: the drive can still be missing at the next refresh, when the database no longer has them.
    _goneApps
      ..addEntries(appsFromDatabaseBefore
          .where((application) => uninstalled.contains(application.packageName))
          .map((application) => MapEntry(application.packageName, application)))
      ..removeWhere((packageName, _) => _applications.containsKey(packageName));

    _launcherSections.clear();
    _launcherSections.addAll(categories);
    _launcherSections.addAll(spacers);
    _launcherSections.sort((ls0, ls1) => ls0.order.compareTo(ls1.order));

    Map<String, List<AppCategory>> appsCategoriesByPackage = {};
    if (appsCategories.isNotEmpty) {
      for (AppCategory appCategory in appsCategories) {
        (appsCategoriesByPackage[appCategory.appPackageName] ??= [])
            .add(appCategory);
      }
    }

    for (final application in [..._unavailableApps.values, ..._goneApps.values]) {
      for (final appCategory in appsCategoriesByPackage[application.packageName] ?? const <AppCategory>[]) {
        application.categoryOrders[appCategory.categoryId] = appCategory.order;
      }
    }

    final List<App> newAppsToCategorize = [];

    for (App application in _applications.values) {
      Map? applicationFromSystem =
          appsFromSystemByPackageName[application.packageName]?.$1;

      if (applicationFromSystem != null) {
        if (applicationFromSystem.containsKey('action')) {
          application.action = applicationFromSystem['action'];
        }
        if (applicationFromSystem.containsKey('sideloaded')) {
          application.sideloaded = applicationFromSystem['sideloaded'];
        }
      }

      if (_categoriesById.isNotEmpty) {
        List<AppCategory>? currentApplicationCategories =
            appsCategoriesByPackage[application.packageName];

        if (currentApplicationCategories != null) {
          for (AppCategory appCategory in currentApplicationCategories) {
            final category = _categoriesById[appCategory.categoryId];
            if (category != null) {
              application.categoryOrders[category.id] = appCategory.order;
              if (!application.hidden) {
                category.applications.add(application);
              }
            }
          }
        } else if (!knownPackageNames.contains(application.packageName)) {
          // This app was newly installed while the launcher was offline or rebooting.
          // Existing apps with zero categories were intentionally removed by the user.
          final shouldAutoAdd = _settingsService?.autoAddNewApps ?? true;
          if (shouldAutoAdd) {
            newAppsToCategorize.add(application);
          }
        }
      }
    }

    if (newAppsToCategorize.isNotEmpty) {
      await _assignCategoriesForNewApps(newAppsToCategorize);
    }

    for (Category category in _categoriesById.values) {
      sortCategory(category);
    }

    if (shouldNotifyListeners) {
      notifyListeners();
    }
  }

  void sortCategory(Category category) {
    if (category.sort == CategorySort.alphabetical) {
      category.applications
          .sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    } else if (category.sort == CategorySort.lastUsed) {
      category.applications.sort((a, b) {
        final aTime =
            a.lastLaunchedAt ?? DateTime.fromMillisecondsSinceEpoch(0);
        final bTime =
            b.lastLaunchedAt ?? DateTime.fromMillisecondsSinceEpoch(0);
        return bTime.compareTo(aTime); // Descending (newest first)
      });
    } else {
      category.applications.sort((a, b) {
        final aOrder = a.categoryOrders[category.id] ?? double.infinity;
        final bOrder = b.categoryOrders[category.id] ?? double.infinity;
        if (aOrder == bOrder) {
          return a.packageName.compareTo(b.packageName);
        }
        return aOrder.compareTo(bOrder);
      });
    }
  }

  /// Assigns persisted category membership and manual order for newly installed apps
  /// that are missing AppsCategories rows.
  Future<void> _assignCategoriesForNewApps(Iterable<App> newApps) async {
    if (newApps.isEmpty || _categoriesById.isEmpty) {
      return;
    }

    final Map<int, List<App>> appsByCategoryId = {};
    for (final app in newApps) {
      final targetCategory = _findTargetCategoryForNewApp(app.sideloaded);
      if (targetCategory == null) {
        continue;
      }
      (appsByCategoryId[targetCategory.id] ??= []).add(app);
    }

    final List<AppsCategoriesCompanion> batch = [];
    for (final entry in appsByCategoryId.entries) {
      final category = _categoriesById[entry.key];
      if (category == null) {
        continue;
      }

      final sortedApps = List<App>.from(entry.value)
        ..sort((a, b) => a.packageName.compareTo(b.packageName));
      int nextOrder = await _database.nextAppCategoryOrder(category.id) ?? 0;

      for (final app in sortedApps) {
        batch.add(AppsCategoriesCompanion.insert(
          categoryId: category.id,
          appPackageName: app.packageName,
          order: nextOrder,
        ));
        app.categoryOrders[category.id] = nextOrder;
        if (!app.hidden) {
          category.applications.add(app);
        }
        nextOrder++;
      }
    }

    if (batch.isNotEmpty) {
      await _database.insertAppsCategories(batch);
    }
  }

  /// Finds the appropriate category for a newly installed app.
  /// Returns "TV Apps" for TV apps, "Non-TV Apps" for sideloaded apps,
  /// or falls back to first non-Favorites category if defaults don't exist.
  Category? _findTargetCategoryForNewApp(bool isSideloaded) {
    if (_categoriesById.isEmpty) return null;

    if (_categoriesByNameCache == null) {
      _categoriesByNameCache = {};
      for (var c in _categoriesById.values) {
        _categoriesByNameCache!.putIfAbsent(c.name.toLowerCase(), () => c);
      }
      try {
        _fallbackCategoryCache = _categoriesById.values.firstWhere(
          (c) => c.name.toLowerCase() != 'favorites',
          orElse: () => _categoriesById.values.first,
        );
      } catch (_) {
        _fallbackCategoryCache = null;
      }
    }

    final targetName = isSideloaded ? "non-tv apps" : "tv apps";
    return _categoriesByNameCache![targetName] ?? _fallbackCategoryCache;
  }

  /// The app's banner, or an empty list when it has none. Returns the same future until the app or its
  /// custom banner changes.
  Future<Uint8List> getAppBanner(String packageName) =>
      _bannerCache[packageName] ??= _loadAppBanner(packageName);

  Future<Uint8List> _loadAppBanner(String packageName) async {
    try {
      final prefs = await _prefsAsync;
      final customBannerPath = prefs.getString('custom_banner_$packageName');
      if (customBannerPath != null) {
        final file = File(customBannerPath);
        if (await file.exists()) {
          return await file.readAsBytes();
        }
      }
    } on FileSystemException {
      // File was deleted between check and read - clear stale reference
      final prefs = await _prefsAsync;
      await prefs.remove('custom_banner_$packageName');
    } catch (_) {
      // Ignore other errors reading custom banner
    }

    return _fLauncherChannel.getApplicationBanner(packageName);
  }

  Future<void> setCustomAppBanner(String packageName, String imagePath) async {
    final prefs = await _prefsAsync;
    await prefs.setString('custom_banner_$packageName', imagePath);
    _bannerCache.remove(packageName);
    notifyListeners();
  }

  Future<void> removeCustomAppBanner(String packageName) async {
    final prefs = await _prefsAsync;
    final customBannerPath = prefs.getString('custom_banner_$packageName');
    if (customBannerPath != null) {
      try {
        await File(customBannerPath).delete();
      } catch (_) {
        // Ignore file deletion errors
      }
    }
    await prefs.remove('custom_banner_$packageName');
    _bannerCache.remove(packageName);
    notifyListeners();
  }

  Future<bool> hasCustomBanner(String packageName) async {
    final prefs = await _prefsAsync;
    return prefs.containsKey('custom_banner_$packageName');
  }

  App? getApp(String packageName) => _applications[packageName];

  /// The app's icon. Returns the same future until the app changes.
  Future<Uint8List> getAppIcon(String packageName) =>
      _iconCache[packageName] ??= _loadAppIcon(packageName);

  Future<Uint8List> _loadAppIcon(String packageName) async {
    final bytes = await _fLauncherChannel.getApplicationIcon(packageName);
    if (bytes.isEmpty) {
      // Every app has an icon, so this was a failure: let the next request try again.
      _iconCache.remove(packageName);
    }
    return bytes;
  }

  Future<void> launchApp(App app) async {
    // Open the app first; the bookkeeping must not make the user wait.
    final launched = app.action == null
        ? _fLauncherChannel.launchApp(app.packageName)
        : _fLauncherChannel.launchActivityFromAction(app.action!);

    app.lastLaunchedAt = DateTime.now();
    for (final categoryId in app.categoryOrders.keys) {
      final category = _categoriesById[categoryId];
      if (category != null && category.sort == CategorySort.lastUsed) {
        sortCategory(category);
      }
    }
    notifyListeners();

    await Future.wait([
      launched,
      _database.updateApp(app.packageName,
          AppsCompanion(lastLaunchedAt: Value(app.lastLaunchedAt))),
    ]);
  }

  /// Force closes an app. Returns {ok, message}.
  Future<Map<String, dynamic>> forceStopApplication(App app) =>
      _fLauncherChannel.forceStopApp(app.packageName);

  /// How long closing the other apps may hold up opening the chosen one.
  static const optimizeTimeout = Duration(seconds: 10);

  /// Optimize mode: closes every other running app, then opens [app]. The app is opened even when closing the
  /// others failed (for example Network debugging is off), so the cleanup never blocks the main action; the
  /// result says what happened. Returns {ok, message, closed}.
  Future<Map<String, dynamic>> launchOptimized(App app) async {
    Map<String, dynamic> result;
    try {
      // SelfAdb stops closing apps after the same time, so nothing is closed behind the opened app.
      result = await _fLauncherChannel.closeAllAppsExcept(app.packageName).timeout(optimizeTimeout);
    } on TimeoutException {
      result = {
        'ok': false,
        'message': 'The TV did not answer. Accept the "Allow debugging?" prompt if it is on screen.',
        'closed': <String>[],
      };
    } catch (e) {
      result = {'ok': false, 'message': e.toString(), 'closed': <String>[]};
    }
    await launchApp(app);
    return result;
  }

  Future<void> openAppInfo(App app) =>
      _fLauncherChannel.openAppInfo(app.packageName);

  Future<void> uninstallApp(App app) =>
      _fLauncherChannel.uninstallApp(app.packageName);

  Future<void> openSettings() => _fLauncherChannel.openSettings();

  Future<bool> isDefaultLauncher() => _fLauncherChannel.isDefaultLauncher();

  Future<void> startAmbientMode() => _fLauncherChannel.startAmbientMode();

  Future<void> addToCategory(App app, Category category,
      {bool shouldNotifyListeners = true}) async {
    await addAllToCategory([app], category,
        shouldNotifyListeners: shouldNotifyListeners);
  }

  Future<void> addAllToCategory(Iterable<App> apps, Category category,
      {bool shouldNotifyListeners = true}) async {
    if (apps.isEmpty) return;

    final categoryFound = _categoriesById[category.id];
    if (categoryFound == null) return;

    int nextOrder = await _database.nextAppCategoryOrder(categoryFound.id) ?? 0;
    List<AppsCategoriesCompanion> batch = [];

    // Looked up after the wait above, so a second call that ran in the meantime is seen.
    final present = {for (final app in categoryFound.applications) app.packageName};
    for (final app in apps) {
      if (app.categoryOrders.containsKey(categoryFound.id) || !present.add(app.packageName)) continue;
      batch.add(AppsCategoriesCompanion.insert(
        categoryId: categoryFound.id,
        appPackageName: app.packageName,
        order: nextOrder,
      ));
      app.categoryOrders[categoryFound.id] = nextOrder;
      if (!app.hidden && !_unavailableApps.containsKey(app.packageName)) {
        categoryFound.applications.add(app);
      }
      nextOrder++;
    }

    if (batch.isNotEmpty) await _database.insertAppsCategories(batch);

    sortCategory(
        categoryFound); // also for new apps, which arrive without notify
    if (shouldNotifyListeners) {
      notifyListeners();
    }
  }

  Future<void> removeFromCategory(App application, Category category) async {
    await _database.deleteAppCategory(category.id, application.packageName);
    final categoryFound = _categoriesById[category.id];
    if (categoryFound != null) {
      application.categoryOrders.remove(categoryFound.id);
      categoryFound.applications.remove(application);

      notifyListeners();
    }
  }

  /// Auto-populates a category based on its special name
  /// For TV Apps: adds all non-sideloaded apps
  /// For Non-TV Apps: adds all sideloaded apps
  Future<void> autoPopulateCategory(Category category) async {
    // Get the actual category from internal map
    if (!_categoriesById.containsKey(category.id)) {
      return;
    }
    Category actualCategory = _categoriesById[category.id]!;

    Iterable<App> appsToAdd;

    switch (actualCategory.name) {
      case 'TV Apps':
        appsToAdd =
            _applications.values.where((app) => !app.sideloaded && !app.hidden);
        break;
      case 'Non-TV Apps':
        appsToAdd =
            _applications.values.where((app) => app.sideloaded && !app.hidden);
        break;
      default:
        return; // Not a special category
    }

    await addAllToCategory(appsToAdd, actualCategory);
  }

  // === FAVORITES METHODS ===

  /// Gets the Favorites category, creating it if it doesn't exist
  Future<Category> getOrCreateFavoritesCategory() async {
    // Look for existing Favorites category
    Category? favorites = _categoriesById.values
        .firstWhereOrNull((category) => category.name == 'Favorites');

    if (favorites != null) {
      return favorites;
    }

    // Create Favorites category if it doesn't exist
    int categoryId =
        await addCategory('Favorites', shouldNotifyListeners: false);
    return _categoriesById[categoryId]!;
  }

  /// Checks if an app is in the Favorites category
  bool isAppInFavorites(App app) {
    Category? favorites = _categoriesById.values
        .firstWhereOrNull((category) => category.name == 'Favorites');

    if (favorites == null) {
      return false;
    }

    return favorites.applications.any((a) => a.packageName == app.packageName);
  }

  /// Adds an app to Favorites
  Future<void> addToFavorites(App app) async {
    Category favorites = await getOrCreateFavoritesCategory();

    // Check if already in favorites
    if (!favorites.applications.any((a) => a.packageName == app.packageName)) {
      await addToCategory(app, favorites);
    }
  }

  /// Removes an app from Favorites
  Future<void> removeFromFavorites(App app) async {
    Category? favorites = _categoriesById.values
        .firstWhereOrNull((category) => category.name == 'Favorites');

    if (favorites != null) {
      await removeFromCategory(app, favorites);
    }
  }

  /// Toggles an app in/out of Favorites
  Future<void> toggleFavorite(App app) async {
    if (isAppInFavorites(app)) {
      await removeFromFavorites(app);
    } else {
      await addToFavorites(app);
    }
  }

  Future<void> saveApplicationOrderInCategory(Category category) async {
    if (!_categoriesById.containsKey(category.id)) {
      return;
    }

    Category categoryFound = _categoriesById[category.id]!;
    List<App> applications = categoryFound.applications;
    List<AppsCategoriesCompanion> orderedAppCategories = [];

    for (int i = 0; i < applications.length; ++i) {
      applications[i].categoryOrders[categoryFound.id] = i;
      orderedAppCategories.add(AppsCategoriesCompanion(
        categoryId: Value(categoryFound.id),
        appPackageName: Value(applications[i].packageName),
        order: Value(i),
      ));
    }
    await _database.replaceAppsCategories(orderedAppCategories);
    notifyListeners();
  }

  Future<void> moveAppToAdjacentCategory(
      App app, Category currentCategory, AxisDirection direction) async {
    int currentSectionIndex = _launcherSections.indexOf(currentCategory);
    if (currentSectionIndex == -1) {
      return;
    }

    Category? targetCategory;

    // Find next valid category (skip spacers)
    if (direction == AxisDirection.down) {
      for (int i = currentSectionIndex + 1; i < _launcherSections.length; i++) {
        if (_launcherSections[i] is Category) {
          targetCategory = _launcherSections[i] as Category;
          break;
        }
      }
    } else if (direction == AxisDirection.up) {
      for (int i = currentSectionIndex - 1; i >= 0; i--) {
        if (_launcherSections[i] is Category) {
          targetCategory = _launcherSections[i] as Category;
          break;
        }
      }
    }

    if (targetCategory == null) {
      return;
    }

    // Remove from current
    await removeFromCategory(app, currentCategory);

    // Add to target
    // DB Insert Logic
    // 1. Get current items in target
    List<App> targetApps = targetCategory.applications;

    // 2. Adjust local list
    if (direction == AxisDirection.down) {
      targetApps.insert(0, app); // Insert at top
    } else {
      targetApps.add(app); // Insert at bottom
    }

    int newIndex = direction == AxisDirection.down ? 0 : targetApps.length - 1;
    setPendingReorderFocus(app.packageName, targetCategory.id, newIndex);

    // 3. Update orders for all items in target category
    List<AppsCategoriesCompanion> orderedAppCategories = [];
    for (int i = 0; i < targetApps.length; ++i) {
      App a = targetApps[i];
      a.categoryOrders[targetCategory.id] = i; // Update local map
      orderedAppCategories.add(AppsCategoriesCompanion(
        categoryId: Value(targetCategory.id),
        appPackageName: Value(a.packageName),
        order: Value(i),
      ));
    }

    // 4. Batch DB update
    await _database.replaceAppsCategories(orderedAppCategories);

    notifyListeners();
  }

  void reorderApplication(Category category, int oldIndex, int newIndex) {
    if (!_categoriesById.containsKey(category.id)) {
      return;
    }
    Category categoryFound = _categoriesById[category.id]!;
    List<App> applications = categoryFound.applications;
    App application = applications.removeAt(oldIndex);
    applications.insert(newIndex, application);

    notifyListeners();
  }

  void cancelReorderApplication(Category category) {
    if (!_categoriesById.containsKey(category.id)) {
      return;
    }
    Category categoryFound = _categoriesById[category.id]!;
    sortCategory(categoryFound);
    notifyListeners();
  }

  Future<int> addCategory(String categoryName,
      {CategorySort sort = Category.Sort,
      CategoryType type = Category.Type,
      int columnsCount = Category.ColumnsCount,
      int rowHeight = Category.RowHeight,
      bool shouldNotifyListeners = true}) async {
    int order = _launcherSections.length;
    int newCategoryId = -1;

    try {
      newCategoryId = await _database.transaction(() async {
        int newCategoryId = await _database.insertCategory(
            CategoriesCompanion.insert(
                name: categoryName,
                order: order,
                sort: Value(sort),
                type: Value(type),
                columnsCount: Value(columnsCount),
                rowHeight: Value(rowHeight)));
        return newCategoryId;
      });

      Category newCategory = Category(
          id: newCategoryId,
          name: categoryName,
          sort: sort,
          type: type,
          columnsCount: columnsCount,
          rowHeight: rowHeight,
          order: order);

      _categoriesById[newCategoryId] = newCategory;
      _invalidateCategoryCache();
      _launcherSections.add(newCategory);

      if (shouldNotifyListeners) {
        notifyListeners();
      }
    } catch (ex) {}

    return newCategoryId;
  }

  Future<void> updateCategory(int categoryId, String name, CategorySort sort,
      CategoryType type, int columnsCount, int rowHeight,
      {bool shouldNotifyListeners = true}) async {
    Category? category = _categoriesById[categoryId];
    assert(category != null);

    await _database.updateCategory(
        categoryId,
        CategoriesCompanion(
            name: Value(name),
            sort: Value(sort),
            type: Value(type),
            columnsCount: Value(columnsCount),
            rowHeight: Value(rowHeight)));

    CategorySort oldSort = category!.sort;

    category.name = name;
    _invalidateCategoryCache();
    category.sort = sort;
    category.type = type;
    category.columnsCount = columnsCount;
    category.rowHeight = rowHeight;

    if (oldSort != sort) {
      sortCategory(category);
    }

    if (shouldNotifyListeners) {
      notifyListeners();
    }
  }

  Future<void> addSpacer(int height) async {
    int order = launcherSections.length;
    int spacerId = await _database.insertSpacer(
        LauncherSpacersCompanion.insert(height: height, order: order));

    _launcherSections
        .add(LauncherSpacer(id: spacerId, height: height, order: order));

    notifyListeners();
  }

  Future<void> updateSpacerHeight(LauncherSpacer spacer, int height) async {
    await _database.updateSpacer(
        spacer.id, LauncherSpacersCompanion(height: Value(height)));

    spacer.height = height;
    notifyListeners();
  }

  Future<void> renameCategory(Category category, String categoryName) async {
    await _database.updateCategory(
        category.id, CategoriesCompanion(name: Value(categoryName)));

    final categoryFound = _categoriesById[category.id];
    if (categoryFound != null) {
      categoryFound.name = categoryName;
      _invalidateCategoryCache();
      notifyListeners();
    }
  }

  Future<void> deleteSection(LauncherSection sectionToDelete) async {
    // Looked up by id, because a refresh replaces the objects. Taken off the list before anything is awaited: a
    // second press on Delete then finds nothing to do, instead of deleting the section that moved into its place.
    final index = _launcherSections.indexWhere((section) =>
        section.runtimeType == sectionToDelete.runtimeType && section.id == sectionToDelete.id);
    if (index < 0) return;
    final section = _launcherSections.removeAt(index);

    if (section is Category) {
      // Hidden and switched off apps are not in section.applications, but belong to it just the same.
      final appsInCategory = [
        ...section.applications,
        ..._applications.values.where(
            (app) => app.hidden && app.categoryOrders.containsKey(section.id)),
        ..._unavailableApps.values
            .where((app) => app.categoryOrders.containsKey(section.id)),
      ];
      for (final app in appsInCategory) {
        app.categoryOrders.remove(section.id);
      }

      // Gone before a new home is looked up, or the section could be picked as its own replacement.
      _categoriesById.remove(section.id);
      _invalidateCategoryCache();

      final Map<Category, List<App>> fallbackGroups = {};
      for (final app in appsInCategory) {
        final hasOtherCategories = app.categoryOrders.keys
            .any(_categoriesById.containsKey);
        if (!hasOtherCategories) {
          final targetCategory = _findTargetCategoryForNewApp(app.sideloaded);
          if (targetCategory != null) {
            (fallbackGroups[targetCategory] ??= []).add(app);
          }
        }
      }

      for (final entry in fallbackGroups.entries) {
        await addAllToCategory(entry.value, entry.key,
            shouldNotifyListeners: false);
      }

      await _database.deleteCategory(section.id);
    } else {
      await _database.deleteSpacer(section.id);
    }

    notifyListeners();
  }

  void moveSectionInMemory(int oldIndex, int newIndex) {
    if (oldIndex < 0 ||
        oldIndex >= _launcherSections.length ||
        newIndex < 0 ||
        newIndex >= _launcherSections.length) return;

    final section = _launcherSections.removeAt(oldIndex);
    _launcherSections.insert(newIndex, section);
    notifyListeners();
  }

  Future<void> persistSectionsOrder() async {
    List<CategoriesCompanion> orderedCategories = [];
    List<LauncherSpacersCompanion> orderedSpacers = [];

    for (int i = 0; i < _launcherSections.length; ++i) {
      LauncherSection section = _launcherSections[i];
      // Update the order property on the object itself
      if (section is Category)
        section.order = i;
      else if (section is LauncherSpacer) section.order = i;

      if (section is Category) {
        orderedCategories
            .add(CategoriesCompanion(id: Value(section.id), order: Value(i)));
      } else {
        orderedSpacers.add(
            LauncherSpacersCompanion(id: Value(section.id), order: Value(i)));
      }
    }

    await Future.wait([
      _database.updateCategories(orderedCategories),
      _database.updateSpacers(orderedSpacers)
    ]);
  }

  Future<void> moveSection(int oldIndex, int newIndex) async {
    moveSectionInMemory(oldIndex, newIndex);
    await persistSectionsOrder();
  }

  Future<void> hideApplication(App application) async {
    await _database.updateApp(
        application.packageName, const AppsCompanion(hidden: Value(true)));

    final applicationFound = _applications[application.packageName];
    if (applicationFound != null) {
      applicationFound.hidden = true;

      for (int categoryId in applicationFound.categoryOrders.keys) {
        final category = _categoriesById[categoryId];
        if (category != null) {
          category.applications.removeWhere((application0) =>
              application0.packageName == application.packageName);
        }
      }

      notifyListeners();
    }
  }

  Future<void> showApplication(App application) async {
    await _database.updateApp(
        application.packageName, const AppsCompanion(hidden: Value(false)));

    final applicationFound = _applications[application.packageName];
    if (applicationFound != null) {
      applicationFound.hidden = false;

      for (int categoryId in application.categoryOrders.keys) {
        final category = _categoriesById[categoryId];
        if (category != null) {
          category.applications.add(application);
          sortCategory(category);
        }
      }

      notifyListeners();
    }
  }

  Future<void> setCategoryType(Category category, CategoryType type,
      {bool shouldNotifyListeners = true}) async {
    await _database.updateCategory(
        category.id, CategoriesCompanion(type: Value(type)));

    final categoryFound = _categoriesById[category.id];
    if (categoryFound != null) {
      categoryFound.type = type;

      if (shouldNotifyListeners) {
        notifyListeners();
      }
    }
  }

  Future<void> setCategorySort(Category category, CategorySort sort) async {
    await _database.updateCategory(
        category.id, CategoriesCompanion(sort: Value(sort)));
    final categoryFound = _categoriesById[category.id];
    if (categoryFound != null) {
      categoryFound.sort = sort;
      sortCategory(categoryFound);

      notifyListeners();
    }
  }

  Future<void> setCategoryColumnsCount(
      Category category, int columnsCount) async {
    await _database.updateCategory(
        category.id, CategoriesCompanion(columnsCount: Value(columnsCount)));

    final categoryFound = _categoriesById[category.id];
    if (categoryFound != null) {
      categoryFound.columnsCount = columnsCount;

      notifyListeners();
    }
  }

  Future<void> setCategoryRowHeight(Category category, int rowHeight) async {
    await _database.updateCategory(
        category.id, CategoriesCompanion(rowHeight: Value(rowHeight)));

    final categoryFound = _categoriesById[category.id];
    if (categoryFound != null) {
      categoryFound.rowHeight = rowHeight;
      notifyListeners();
    }
  }
}
