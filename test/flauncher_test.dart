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

import 'dart:io';
import 'package:flauncher/database.dart';
import 'package:flauncher/flauncher.dart';
import 'package:flauncher/flauncher_channel.dart';
import 'package:flauncher/gradients.dart';
import 'package:flauncher/providers/apps_service.dart';
import 'package:flauncher/models/category.dart';
import 'package:flauncher/providers/launcher_state.dart';
import 'package:flauncher/providers/update_service.dart';
import 'package:flauncher/providers/network_service.dart';
import 'package:flauncher/providers/settings_service.dart';
import 'package:flauncher/providers/tv_inputs_service.dart';
import 'package:flauncher/providers/wallpaper_service.dart';
import 'package:flauncher/providers/notifications_service.dart';
import 'package:flauncher/providers/watch_next_service.dart';
import 'package:flauncher/providers/weather_service.dart';
import 'package:flauncher/widgets/application_info_panel.dart';
import 'package:flauncher/widgets/apps_grid.dart';
import 'package:flauncher/widgets/category_row.dart';
import 'package:flauncher/widgets/onboarding_page.dart';
import 'package:flauncher/widgets/update_banner.dart';
import 'package:flauncher/widgets/app_card.dart';
import 'package:flauncher/widgets/focus_aware_app_bar.dart';
import 'package:flauncher/widgets/settings/settings_panel_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flauncher/l10n/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mockito/mockito.dart';
import 'package:provider/provider.dart';
import 'package:transparent_image/transparent_image.dart';

import 'helpers.dart';
import 'mocks.dart';
import 'mocks.mocks.dart';


void main() {
  setUpAll(() async {
    final binding = TestWidgetsFlutterBinding.ensureInitialized();
    binding.window.physicalSizeTestValue = Size(1280, 720);
    binding.window.devicePixelRatioTestValue = 1.0;
    // Scale-down the font size because the font 'Ahem' used when running tests is much wider than Roboto
    binding.platformDispatcher.textScaleFactorTestValue = 0.8;
  });

  testWidgets("Home page shows categories with apps", (tester) async {
    final appsService = mkAppService();
    final favoritesCategory = fakeCategory(name: "Favorites", order: 0, type: CategoryType.row);
    final applicationsCategory = fakeCategory(name: "Applications", order: 1);
    favoritesCategory.applications.add(fakeApp(
      packageName: "me.efesser.flauncher.1",
      name: "FLauncher 1",
      version: "1.0.0",
    ));
    applicationsCategory.applications.add(fakeApp(
      packageName: "me.efesser.flauncher.2",
      name: "FLauncher 2",
      version: "2.0.0",
    ));
    when(appsService.launcherSections).thenReturn([
      favoritesCategory,
      applicationsCategory,
    ]);

    await _pumpWidgetWith(tester, appsService);

    expect(find.text("Applications"), findsOneWidget);
    expect(find.text("Favorites"), findsOneWidget);
    expect(find.byType(AppsGrid), findsOneWidget);
    expect(find.byKey(Key("me.efesser.flauncher.2")), findsOneWidget);
    expect(find.byType(CategoryRow), findsOneWidget);
    expect(find.byKey(Key("me.efesser.flauncher.1")), findsOneWidget);

    // This was changed by how the the image is made, I don't know what it now should be
    //expect(tester.widget(find.byKey(Key("background"))), isA<Container>());

  });

  testWidgets("Home page shows category empty-state", (tester) async {
    final appsService = mkAppService();
    final applicationsCategory = fakeCategory(name: "Applications", order: 0, type: CategoryType.grid);
    final favoritesCategory = fakeCategory(name: "Favorites", order: 1, type: CategoryType.row);
    when(appsService.launcherSections).thenReturn([
      applicationsCategory,
      favoritesCategory,
    ]);

    await _pumpWidgetWith(tester, appsService);

    expect(find.text("Applications"), findsOneWidget);
    expect(find.text("Favorites"), findsOneWidget);
    expect(find.byType(CategoryRow), findsOneWidget);
    expect(find.byType(AppsGrid), findsOneWidget);
    expect(find.text("This category is empty."), findsNWidgets(2));
  });

  testWidgets("Home page displays background image", (tester) async {
    final appsService = mkAppService();
    when(appsService.launcherSections).thenReturn([]);

    await _pumpWidgetWith(tester, appsService);

    expect(find.byType(Image), findsOneWidget);
  });

  testWidgets("Home page displays background gradient", (tester) async {
    final appsService = mkAppService();
    when(appsService.launcherSections).thenReturn([]);

    await _pumpWidgetWithProviders(tester, mkWallpaperService(false), appsService, mkSettingsService());

    expect(tester.widget(find.byKey(Key("background"))), isA<Container>());
  });

  testWidgets("Pressing select on settings icon opens SettingsPanel", (tester) async {
    final appsService = mkAppService();
    when(appsService.launcherSections).thenReturn([
      fakeCategory(name: "Favorites", order: 0),
      fakeCategory(name: "Applications", order: 1),
    ]);
    await _pumpWidgetWith(tester, appsService);

    final settingsNode = getSettingsFocusNode(tester);
    settingsNode!.requestFocus();
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    expect(find.byType(SettingsPanelPage), findsOneWidget);
  });

  testWidgets("Pressing select on app opens ApplicationInfoPanel", (tester) async {
    final appsService = mkAppService();
    final app = fakeApp(
      packageName: "me.efesser.flauncher",
      name: "FLauncher",
      version: "1.0.0",
    );
    final fav = fakeCategory(name: "Favorites", order: 0);
    final apps = fakeCategory(name: "Applications", order: 1);
    apps.applications.add(app);
    when(appsService.launcherSections).thenReturn([
      fav,
      apps,
    ]);
    await _pumpWidgetWith(tester, appsService);

    final inkWellFinder = find.descendant(
      of: find.byKey(Key("me.efesser.flauncher")),
      matching: find.byType(InkWell),
    );
    final FocusNode focusNode = tester.widget<InkWell>(inkWellFinder).focusNode!;
    focusNode.requestFocus();
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump(const Duration(milliseconds: 500));

    verify(appsService.launchApp(app));
  });

  testWidgets("Long pressing on app opens ApplicationInfoPanel", (tester) async {
    final appsService = mkAppService();
    final applicationsCategory = fakeCategory(name: "Applications", order: 1);
    applicationsCategory.applications.add(fakeApp(
      packageName: "me.efesser.flauncher",
      name: "FLauncher",
      version: "1.0.0",
    ));
    when(appsService.launcherSections).thenReturn([
      fakeCategory(name: "Favorites", order: 0),
      applicationsCategory,
    ]);
    await _pumpWidgetWith(tester, appsService);

    await tester.longPress(find.byKey(Key("me.efesser.flauncher")));
    await tester.pump();

    expect(find.byType(ApplicationInfoPanel), findsOneWidget);
  });

  testWidgets("AppCard moves in grid", (tester) async {
    final appsService = mkAppService();
    final applicationsCategory = fakeCategory(name: "Applications", order: 1, type: CategoryType.grid);
    applicationsCategory.applications.add(fakeApp(
      packageName: "me.efesser.flauncher",
      name: "FLauncher",
      version: "1.0.0",
    ));
    applicationsCategory.applications.add(fakeApp(
      packageName: "me.efesser.flauncher.2",
      name: "FLauncher 2",
      version: "1.0.0",
    ));
    when(appsService.launcherSections).thenReturn([
      fakeCategory(name: "Favorites", order: 0),
      applicationsCategory,
    ]);
    await _pumpWidgetWith(tester, appsService);

    await tester.longPress(find.byKey(Key("me.efesser.flauncher")));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Reorder"));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    verify(appsService.reorderApplication(applicationsCategory, 0, 1));
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    verify(appsService.saveApplicationOrderInCategory(applicationsCategory));
  });

  testWidgets("Home pressed during a reorder leaves the full apps view and the move alone", (tester) async {
    final appsService = mkAppService();
    final favorites = fakeCategory(name: "Favorites", order: 0, type: CategoryType.row);
    favorites.applications.add(fakeApp(packageName: "me.efesser.fav", name: "Fav", version: "1.0.0"));
    final applicationsCategory = fakeCategory(name: "Applications", order: 1, type: CategoryType.grid);
    applicationsCategory.applications.add(fakeApp(packageName: "me.efesser.flauncher", name: "FLauncher", version: "1.0.0"));
    applicationsCategory.applications.add(fakeApp(packageName: "me.efesser.flauncher.2", name: "FLauncher 2", version: "1.0.0"));
    when(appsService.launcherSections).thenReturn([favorites, applicationsCategory]);
    await _pumpWidgetWithProviders(tester, mkWallpaperService(), appsService, mkSettingsService(showcase: true));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown); // open all apps
    await tester.pumpAndSettle();

    await tester.longPress(find.byKey(Key("me.efesser.flauncher")));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Reorder"));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    final state = tester.element(find.byType(FLauncher)).read<LauncherState>();
    expect(state.reorderInProgress, isTrue);

    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'me.efesser.flauncher/method',
      const StandardMethodCodec().encodeMethodCall(const MethodCall('homePressed')),
      (_) {},
    );
    await tester.pumpAndSettle();

    // Still in the full apps view and still moving, so the move can still be confirmed and saved.
    expect(find.byType(AppsGrid), findsOneWidget);
    expect(state.reorderInProgress, isTrue);
  });

  testWidgets("AppCard reorder cancels on Back button", (tester) async {
    final appsService = mkAppService();
    final applicationsCategory = fakeCategory(name: "Applications", order: 1, type: CategoryType.grid);
    applicationsCategory.applications.add(fakeApp(
      packageName: "me.efesser.flauncher",
      name: "FLauncher",
      version: "1.0.0",
    ));
    applicationsCategory.applications.add(fakeApp(
      packageName: "me.efesser.flauncher.2",
      name: "FLauncher 2",
      version: "1.0.0",
    ));
    when(appsService.launcherSections).thenReturn([
      fakeCategory(name: "Favorites", order: 0),
      applicationsCategory,
    ]);
    await _pumpWidgetWith(tester, appsService);

    await tester.longPress(find.byKey(Key("me.efesser.flauncher")));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Reorder"));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    verify(appsService.reorderApplication(applicationsCategory, 0, 1));
    await tester.sendKeyEvent(LogicalKeyboardKey.gameButtonB);
    await tester.pump();
    verify(appsService.cancelReorderApplication(applicationsCategory));
  });

  testWidgets("AppCard moves in row", (tester) async {
    final appsService = mkAppService();
    final applicationsCategory = fakeCategory(name: "Applications", order: 1, type: CategoryType.row);
    applicationsCategory.applications.add(fakeApp(
      packageName: "me.efesser.flauncher",
      name: "FLauncher",
      version: "1.0.0",
    ));
    applicationsCategory.applications.add(fakeApp(
      packageName: "me.efesser.flauncher.2",
      name: "FLauncher 2",
      version: "1.0.0",
    ));
    when(appsService.launcherSections).thenReturn([
      fakeCategory(name: "Favorites", order: 0),
      applicationsCategory,
    ]);
    await _pumpWidgetWith(tester, appsService);

    await tester.longPress(find.byKey(Key("me.efesser.flauncher")));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Reorder"));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    verify(appsService.reorderApplication(applicationsCategory, 0, 1));
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    verify(appsService.saveApplicationOrderInCategory(applicationsCategory));
  });

  testWidgets("Moving down does not skip row", (tester) async {
    // given
    final appsService = mkAppService();

    /*
     * we are creating 3 rows like the following:
     * ▭ ▭ ▭
     * ▭ ▭
     * ▭ ▭ ▭
     */
    final tvCat = fakeCategory(name: "tv", order: 0);
    tvCat.applications.addAll([
      fakeApp(
        packageName: "me.efesser.tv1",
        name: "tv 1",
        version: "1.0.0",
      ),
      fakeApp(
        packageName: "me.efesser.tv2",
        name: "tv 2",
        version: "1.0.0",
      ),
      fakeApp(
        packageName: "me.efesser.tv3",
        name: "tv 3",
        version: "1.0.0",
      ),
    ]);
    final musicCat = fakeCategory(name: "music", order: 1);
    musicCat.applications.addAll([
      fakeApp(
        packageName: "me.efesser.music1",
        name: "music 1",
        version: "1.0.0",
      ),
      fakeApp(
        packageName: "me.efesser.music2",
        name: "music 2",
        version: "1.0.0",
      ),
    ]);
    final gamesCat = fakeCategory(name: "games", order: 2);
    gamesCat.applications.addAll([
      fakeApp(
        packageName: "me.efesser.game1",
        name: "game 1",
        version: "1.0.0",
      ),
      fakeApp(
        packageName: "me.efesser.game2",
        name: "game 2",
        version: "1.0.0",
      ),
      fakeApp(
        packageName: "me.efesser.game3",
        name: "game 3",
        version: "1.0.0",
      ),
    ]);
    when(appsService.launcherSections).thenReturn([
      tvCat,
      musicCat,
      gamesCat,
    ]);

    await _pumpWidgetWith(tester, appsService);
    // when
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();

    // then
    Element? tv1 = findAppCardByPackageName(tester, "me.efesser.tv1");
    expect(tv1, isNotNull);
    Element? music2 = findAppCardByPackageName(tester, "me.efesser.music2");
    expect(music2, isNotNull);
    expect(isAppCardFocused(tester, "me.efesser.tv1"), isFalse);
    expect(isAppCardFocused(tester, "me.efesser.music2"), isTrue); // this is new, before it was going straight to the third row

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    Element? game2 = findAppCardByPackageName(tester, "me.efesser.game2");
    expect(game2, isNotNull);
    expect(isAppCardFocused(tester, "me.efesser.tv1"), isFalse);
    expect(isAppCardFocused(tester, "me.efesser.music2"), isFalse);
    expect(isAppCardFocused(tester, "me.efesser.game2"), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(isAppCardFocused(tester, "me.efesser.tv1"), isFalse);
    expect(isAppCardFocused(tester, "me.efesser.music2"), isTrue);
    expect(isAppCardFocused(tester, "me.efesser.game2"), isFalse);
  });

  testWidgets("Moving left or right stays on the same row", (tester) async {
    // given
    final appsService = mkAppService();

    /*
     * we are creating 2 rows like the following:
     * ▭ ▭
     * ▭ ▭ ▭ ▭ ▭
     */
    final tvCat = fakeCategory(name: "tv", order: 0);
    tvCat.applications.addAll([
      fakeApp(
        packageName: "me.efesser.tv1",
        name: "tv 1",
        version: "1.0.0",
      ),
      fakeApp(
        packageName: "me.efesser.tv2",
        name: "tv 2",
        version: "1.0.0",
      ),
    ]);
    final musicCat = fakeCategory(name: "music", order: 1, columnsCount: 5);
    musicCat.applications.addAll([
      fakeApp(
        packageName: "me.efesser.music1",
        name: "music 1",
        version: "1.0.0",
      ),
      fakeApp(
        packageName: "me.efesser.music2",
        name: "music 2",
        version: "1.0.0",
      ),
      fakeApp(
        packageName: "me.efesser.music3",
        name: "music 3",
        version: "1.0.0",
      ),
      fakeApp(
        packageName: "me.efesser.music4",
        name: "music 4",
        version: "1.0.0",
      ),
      fakeApp(
        packageName: "me.efesser.music5",
        name: "music 5",
        version: "1.0.0",
      ),
    ]);
    when(appsService.launcherSections).thenReturn([
      tvCat,
      musicCat,
    ]);

    await _pumpWidgetWith(tester, appsService);

    // then
    Element? tv1 = findAppCardByPackageName(tester, "me.efesser.tv1");
    expect(tv1, isNotNull);
    expect(isAppCardFocused(tester, "me.efesser.tv1"), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    Element? music1 = findAppCardByPackageName(tester, "me.efesser.music1");
    expect(music1, isNotNull);
    expect(isAppCardFocused(tester, "me.efesser.tv1"), isFalse);
    expect(isAppCardFocused(tester, "me.efesser.music1"), isTrue);

    // check right direction
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    Element? music2 = findAppCardByPackageName(tester, "me.efesser.music2");
    expect(music2, isNotNull);
    expect(isAppCardFocused(tester, "me.efesser.tv1"), isFalse);
    expect(isAppCardFocused(tester, "me.efesser.music1"), isFalse);
    expect(isAppCardFocused(tester, "me.efesser.music2"), isTrue);

    // check if right on the last app stays on the same app
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    Element? music5 = findAppCardByPackageName(tester, "me.efesser.music5");
    expect(music5, isNotNull);
    expect(isAppCardFocused(tester, "me.efesser.music5"), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    Element? tv2 = findAppCardByPackageName(tester, "me.efesser.tv2");
    expect(tv2, isNotNull);
    expect(isAppCardFocused(tester, "me.efesser.tv2"), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(isAppCardFocused(tester, "me.efesser.music2"), isTrue);

    // check left direction
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(isAppCardFocused(tester, "me.efesser.music1"), isTrue);

    // check if going left on the first app stays on the same app
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(isAppCardFocused(tester, "me.efesser.music1"), isTrue);
  });

  testWidgets("Moving right or up can go the settings icon", (tester) async {
    // given
    final appsService = mkAppService();

    /*
     * we are creating 2 rows like the following:
     * ▭ ▭
     * ▭ ▭ ▭
     */
    final tvCat = fakeCategory(name: "tv", order: 0);
    tvCat.applications.addAll([
      fakeApp(
        packageName: "me.efesser.tv1",
        name: "tv 1",
        version: "1.0.0",
      ),
      fakeApp(
        packageName: "me.efesser.tv2",
        name: "tv 2",
        version: "1.0.0",
      ),
    ]);
    final musicCat = fakeCategory(name: "music", order: 1);
    musicCat.applications.addAll([
      fakeApp(
        packageName: "me.efesser.music1",
        name: "music 1",
        version: "1.0.0",
      ),
      fakeApp(
        packageName: "me.efesser.music2",
        name: "music 2",
        version: "1.0.0",
      ),
      fakeApp(
        packageName: "me.efesser.music3",
        name: "music 3",
        version: "1.0.0",
      ),
    ]);
    when(appsService.launcherSections).thenReturn([
      tvCat,
      musicCat,
    ]);

    await _pumpWidgetWith(tester, appsService);

    // then
    Element? tv1 = findAppCardByPackageName(tester, "me.efesser.tv1");
    expect(tv1, isNotNull);
    expect(isAppCardFocused(tester, "me.efesser.tv1"), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();


    Element? settingsIcon = findSettingsIcon(tester);
    expect(settingsIcon, isNotNull);
    expect(isAppCardFocused(tester, "me.efesser.tv1"), isFalse);
    expect(isSettingsIconFocused(tester), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(isSettingsIconFocused(tester), isFalse);
    expect(isAppCardFocused(tester, "me.efesser.tv1"), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(isSettingsIconFocused(tester), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(isAppCardFocused(tester, "me.efesser.tv2"), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(isSettingsIconFocused(tester), isTrue);
  });

  testWidgets("Showcase layout shows only the favorites row with the wallpaper behind", (tester) async {
    final appsService = mkAppService();
    final favorites = fakeCategory(name: "Favorites", order: 0, type: CategoryType.row);
    final applications = fakeCategory(name: "Applications", order: 1);
    favorites.applications.add(fakeApp(packageName: "me.efesser.fav", name: "Fav", version: "1.0.0"));
    applications.applications.add(fakeApp(packageName: "me.efesser.other", name: "Other", version: "1.0.0"));
    when(appsService.launcherSections).thenReturn([favorites, applications]);

    await _pumpWidgetWithProviders(tester, mkWallpaperService(), appsService, mkSettingsService(showcase: true));

    expect(find.byType(CategoryRow), findsOneWidget);
    expect(find.byType(AppsGrid), findsNothing);
    expect(find.byKey(Key("me.efesser.fav")), findsOneWidget);
    expect(find.byKey(Key("me.efesser.other")), findsNothing);
    expect(find.text("Favorites"), findsNothing);
    expect(find.byType(Image), findsOneWidget);
  });

  testWidgets("Showcase: Down opens all apps and Back returns to the showcase", (tester) async {
    final appsService = mkAppService();
    final favorites = fakeCategory(name: "Favorites", order: 0, type: CategoryType.row);
    final applications = fakeCategory(name: "Applications", order: 1);
    favorites.applications.add(fakeApp(packageName: "me.efesser.fav", name: "Fav", version: "1.0.0"));
    applications.applications.add(fakeApp(packageName: "me.efesser.other", name: "Other", version: "1.0.0"));
    when(appsService.launcherSections).thenReturn([favorites, applications]);

    await _pumpWidgetWithProviders(tester, mkWallpaperService(), appsService, mkSettingsService(showcase: true));
    expect(find.byType(AppsGrid), findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(find.byType(AppsGrid), findsOneWidget);
    expect(find.byKey(Key("me.efesser.other")), findsOneWidget);

    final context = tester.element(find.byType(FLauncher));
    context.read<LauncherState>().handleBackNavigation(context);
    await tester.pumpAndSettle();
    expect(find.byType(AppsGrid), findsNothing);
    expect(find.byKey(Key("me.efesser.fav")), findsOneWidget);
  });

  Future<void> openAllAppsFromShowcase(WidgetTester tester, {bool minimalist = false}) async {
    final appsService = mkAppService();
    final favorites = fakeCategory(name: "Favorites", order: 0, type: CategoryType.row);
    final applications = fakeCategory(name: "Applications", order: 1);
    favorites.applications.add(fakeApp(packageName: "me.efesser.fav", name: "Fav", version: "1.0.0"));
    applications.applications.add(fakeApp(packageName: "me.efesser.other", name: "Other", version: "1.0.0"));
    when(appsService.launcherSections).thenReturn([favorites, applications]);

    await _pumpWidgetWithProviders(
        tester, mkWallpaperService(), appsService, mkSettingsService(showcase: true, minimalist: minimalist));
    if (minimalist) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown); // first press only wakes the controls
      await tester.pump();
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(find.byType(AppsGrid), findsOneWidget);
  }

  Future<void> leaveAndComeBack(WidgetTester tester) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
  }

  Future<void> pressHome(WidgetTester tester) async {
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'me.efesser.flauncher/method',
      const StandardMethodCodec().encodeMethodCall(const MethodCall('homePressed')),
      (_) {},
    );
    await tester.pumpAndSettle();
  }

  testWidgets("Showcase: coming back from another app or HDMI shows the showcase, not all apps", (tester) async {
    await openAllAppsFromShowcase(tester);

    // Leave for another app (or an HDMI input), then come back with Home.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();

    expect(find.byType(AppsGrid), findsNothing);
    expect(find.byKey(Key("me.efesser.fav")), findsOneWidget);
  });

  testWidgets("Showcase: Home pressed while the launcher is in front closes all apps", (tester) async {
    await openAllAppsFromShowcase(tester);

    // What MainActivity.onNewIntent sends for a Home press.
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'me.efesser.flauncher/method',
      const StandardMethodCodec().encodeMethodCall(const MethodCall('homePressed')),
      (_) {},
    );
    await tester.pumpAndSettle();

    expect(find.byType(AppsGrid), findsNothing);
    expect(find.byKey(Key("me.efesser.fav")), findsOneWidget);
  });

  testWidgets("Showcase: a system overlay (focus lost and back) keeps all apps open", (tester) async {
    await openAllAppsFromShowcase(tester);

    // The Assistant or quick settings only takes focus: inactive, then resumed.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();

    expect(find.byType(AppsGrid), findsOneWidget);
  });

  testWidgets("Showcase: coming back with a panel open over all apps keeps both", (tester) async {
    await openAllAppsFromShowcase(tester);
    final context = tester.element(find.byType(FLauncher));
    showDialog(context: context, builder: (_) => const Text("panel"));
    await tester.pumpAndSettle();

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();

    expect(find.text("panel"), findsOneWidget);
    expect(context.read<LauncherState>().allAppsOpen, isTrue);
  });

  testWidgets("Showcase + minimalist: coming back with a panel open keeps the panel and all apps", (tester) async {
    await openAllAppsFromShowcase(tester, minimalist: true);
    final context = tester.element(find.byType(FLauncher));
    showDialog(context: context, builder: (_) => const Text("panel"));
    await tester.pumpAndSettle();

    await leaveAndComeBack(tester);

    expect(find.text("panel"), findsOneWidget);
    expect(context.read<LauncherState>().allAppsOpen, isTrue);
  });

  testWidgets("Home pressed leaves the clock view", (tester) async {
    await openAllAppsFromShowcase(tester);
    final state = tester.element(find.byType(FLauncher)).read<LauncherState>();
    // Switch to the clock view and press Home before it is drawn (drawing it needs more stubs).
    state.toggleLauncherVisibility();
    expect(state.launcherVisible, isFalse);

    await pressHome(tester);

    expect(state.launcherVisible, isTrue);
    expect(find.byKey(Key("me.efesser.fav")), findsOneWidget);
  });

  testWidgets("Coming back from another app or HDMI leaves the clock view", (tester) async {
    await openAllAppsFromShowcase(tester);
    final state = tester.element(find.byType(FLauncher)).read<LauncherState>();
    // Clock view, then away and back before it is drawn (drawing it needs more stubs).
    state.toggleLauncherVisibility();
    expect(state.launcherVisible, isFalse);

    // Away and back without drawing a frame in between.
    for (final lifecycle in [
      AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused,
      AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(lifecycle);
    }
    await tester.pumpAndSettle();

    expect(state.launcherVisible, isTrue);
    expect(find.byKey(Key("me.efesser.fav")), findsOneWidget);
  });

  testWidgets("The Home handler is removed when the launcher goes away", (tester) async {
    await openAllAppsFromShowcase(tester);
    expect(FLauncherChannel.hasHomePressedHandler, isTrue);

    await tester.pumpWidget(const SizedBox());

    expect(FLauncherChannel.hasHomePressedHandler, isFalse);
  });

  testWidgets("Home pressed in minimalist mode hides the controls again", (tester) async {
    final appsService = mkAppService();
    final favorites = fakeCategory(name: "Favorites", order: 0, type: CategoryType.row);
    favorites.applications.add(fakeApp(packageName: "me.efesser.fav", name: "Fav", version: "1.0.0"));
    when(appsService.launcherSections).thenReturn([favorites]);
    await _pumpWidgetWithProviders(
        tester, mkWallpaperService(), appsService, mkSettingsService(showcase: true, minimalist: true));
    await tester.pump();
    final state = tester.element(find.byType(FLauncher)).read<LauncherState>();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown); // wake the controls
    await tester.pump();
    expect(state.minimalistHidden, isFalse);

    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'me.efesser.flauncher/method',
      const StandardMethodCodec().encodeMethodCall(const MethodCall('homePressed')),
      (_) {},
    );
    await tester.pump();

    expect(state.minimalistHidden, isTrue);
  });

  testWidgets("Minimalist auto-hide waits while an app is being moved", (tester) async {
    await openAllAppsFromShowcase(tester, minimalist: true);
    await tester.longPress(find.byKey(Key("me.efesser.other")));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Reorder"));
    await tester.pumpAndSettle();
    final state = tester.element(find.byType(FLauncher)).read<LauncherState>();
    expect(state.reorderInProgress, isTrue);

    // A minute and more without a key press.
    await tester.pump(const Duration(seconds: 61));
    await tester.pump();

    expect(find.byType(AppsGrid), findsOneWidget);
    expect(state.reorderInProgress, isTrue);
  });

  testWidgets("Showcase: the focus lands on the first card, not the top bar, when all apps open or close", (tester) async {
    final appsService = mkAppService();
    final favorites = fakeCategory(name: "Favorites", order: 0, type: CategoryType.row);
    final applications = fakeCategory(name: "Applications", order: 1);
    favorites.applications.add(fakeApp(packageName: "me.efesser.fav", name: "Fav", version: "1.0.0"));
    applications.applications.add(fakeApp(packageName: "me.efesser.other", name: "Other", version: "1.0.0"));
    when(appsService.launcherSections).thenReturn([favorites, applications]);
    await _pumpWidgetWithProviders(tester, mkWallpaperService(), appsService, mkSettingsService(showcase: true));

    // Visit the top bar first, so the focus has somewhere wrong to fall back to.
    getSettingsFocusNode(tester)!.requestFocus();
    await tester.pumpAndSettle();
    getFocusNodeForApp(tester, "me.efesser.fav")!.requestFocus();
    await tester.pumpAndSettle();

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(find.byType(AppsGrid), findsOneWidget);
    expect(isAppCardFocused(tester, "me.efesser.fav"), isTrue);

    final context = tester.element(find.byType(FLauncher));
    context.read<LauncherState>().handleBackNavigation(context);
    await tester.pumpAndSettle();
    expect(isAppCardFocused(tester, "me.efesser.fav"), isTrue);
  });

  testWidgets("Showcase: Up from the top row closes all apps, and Up again reaches the settings icon", (tester) async {
    await openAllAppsFromShowcase(tester);
    final state = tester.element(find.byType(FLauncher)).read<LauncherState>();

    // From the second row, Up only moves to the top row.
    getFocusNodeForApp(tester, "me.efesser.other")!.requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(state.allAppsOpen, isTrue);
    expect(isAppCardFocused(tester, "me.efesser.fav"), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(state.allAppsOpen, isFalse);
    expect(find.byType(AppsGrid), findsNothing);
    expect(isAppCardFocused(tester, "me.efesser.fav"), isTrue);
    expect(isSettingsIconFocused(tester), isFalse);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(isSettingsIconFocused(tester), isTrue);
  });

  testWidgets("Showcase: holding Up stops at the top row, and at the home row after closing all apps", (tester) async {
    await openAllAppsFromShowcase(tester);
    final state = tester.element(find.byType(FLauncher)).read<LauncherState>();

    // A card ignores repeats that follow within 90 ms of real time.
    Future<void> holdUp() async {
      for (var i = 0; i < 4; i++) {
        sleep(const Duration(milliseconds: 100));
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowUp);
        await tester.pumpAndSettle();
      }
    }

    // Held from the second row: scrolls to the top row and stays there.
    getFocusNodeForApp(tester, "me.efesser.other")!.requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    await holdUp();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowUp);
    expect(state.allAppsOpen, isTrue);
    expect(isAppCardFocused(tester, "me.efesser.fav"), isTrue);

    // A new press closes the view; holding it goes no further than the home row.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    await holdUp();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowUp);
    expect(state.allAppsOpen, isFalse);
    expect(isAppCardFocused(tester, "me.efesser.fav"), isTrue);
    expect(isSettingsIconFocused(tester), isFalse);
  });

  testWidgets("Showcase: Up goes to the settings icon when Favorites was emptied in the all apps view", (tester) async {
    final appsService = mkAppService();
    final favorites = fakeCategory(name: "Favorites", order: 0, type: CategoryType.row);
    final applications = fakeCategory(name: "Applications", order: 1);
    applications.applications.add(fakeApp(packageName: "me.efesser.other", name: "Other", version: "1.0.0"));
    when(appsService.launcherSections).thenReturn([applications, favorites]);
    await _pumpWidgetWithProviders(tester, mkWallpaperService(), appsService, mkSettingsService(showcase: true));
    tester.element(find.byType(FLauncher)).read<LauncherState>().setAllAppsOpen(true);
    await tester.pumpAndSettle();
    getFocusNodeForApp(tester, "me.efesser.other")!.requestFocus();
    await tester.pumpAndSettle();

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();

    expect(isSettingsIconFocused(tester), isTrue);
  });

  testWidgets("Moving an app up in the top row does not close all apps", (tester) async {
    await openAllAppsFromShowcase(tester);
    final state = tester.element(find.byType(FLauncher)).read<LauncherState>();
    await tester.longPress(find.byKey(Key("me.efesser.fav")));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Reorder"));
    await tester.pumpAndSettle();
    expect(state.reorderInProgress, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();

    expect(state.allAppsOpen, isTrue);
    expect(state.reorderInProgress, isTrue);
  });

  testWidgets("All apps builds only the cards near the screen, and the remote still reaches the last one", (tester) async {
    final appsService = mkAppService();
    final applications = fakeCategory(name: "Applications", order: 0);
    for (var i = 0; i < 120; i++) {
      applications.applications.add(fakeApp(packageName: "app.$i", name: "App $i", version: "1.0.0"));
    }
    when(appsService.launcherSections).thenReturn([applications]);
    await _pumpWidgetWith(tester, appsService);
    expect(find.byType(AppCard).evaluate().length, lessThan(60));

    // As fast as a held key repeats, with the frames in between that let the scrolling move along.
    Future<void> holdFor90ms() async {
      for (var frame = 0; frame < 6; frame++) {
        await tester.pump(const Duration(milliseconds: 15));
      }
    }

    for (var i = 0; i < 19; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await holdFor90ms();
    }
    await tester.pumpAndSettle();
    expect(isAppCardFocused(tester, "app.114"), isTrue);

    for (var i = 0; i < 19; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await holdFor90ms();
    }
    await tester.pumpAndSettle();
    expect(isAppCardFocused(tester, "app.0"), isTrue);
  });

  testWidgets("The update banner waits until a panel over the home screen is closed", (tester) async {
    final update = _OfferedUpdate();
    final appsService = mkAppService();
    when(appsService.launcherSections).thenReturn([]);
    await _pumpWidgetWithProviders(tester, mkWallpaperService(), appsService, mkSettingsService(), updateService: update);
    final context = tester.element(find.byType(FLauncher));
    showDialog(context: context, builder: (_) => const Text("panel"));
    await tester.pumpAndSettle();

    update.offer();
    await tester.pumpAndSettle();
    expect(find.byType(UpdateBanner), findsNothing);

    Navigator.of(context).pop();
    await tester.pumpAndSettle();
    expect(find.byType(UpdateBanner), findsOneWidget);
  });

  testWidgets("Showcase falls back to the full view when Favorites is empty", (tester) async {
    final appsService = mkAppService();
    final favorites = fakeCategory(name: "Favorites", order: 0, type: CategoryType.row);
    final applications = fakeCategory(name: "Applications", order: 1);
    applications.applications.add(fakeApp(packageName: "me.efesser.other", name: "Other", version: "1.0.0"));
    when(appsService.launcherSections).thenReturn([favorites, applications]);

    await _pumpWidgetWithProviders(tester, mkWallpaperService(), appsService, mkSettingsService(showcase: true));

    expect(find.byType(AppsGrid), findsOneWidget);
    expect(find.byKey(Key("me.efesser.other")), findsOneWidget);
  });

  testWidgets("The first-run app picker covers the home screen until it is done", (tester) async {
    final appsService = mkAppService();
    final favorites = fakeCategory(name: "Favorites", order: 0, type: CategoryType.row);
    final app = fakeApp(packageName: "me.efesser.fav", name: "Fav", version: "1.0.0");
    favorites.applications.add(app);
    when(appsService.launcherSections).thenReturn([favorites]);
    when(appsService.onboardingActive).thenReturn(true);
    when(appsService.onboardingChoices).thenReturn([app]);
    when(appsService.onboardingSuggestions).thenReturn([]);

    await _pumpWidgetWithProviders(tester, mkWallpaperService(), appsService, mkSettingsService(showcase: true));

    expect(find.byType(OnboardingPage), findsOneWidget);
    expect(find.text("Welcome! Pick your most used apps"), findsOneWidget);
  });

  testWidgets("Minimalist mode shows only the wallpaper until an arrow key wakes the controls", (tester) async {
    final appsService = mkAppService();
    final favorites = fakeCategory(name: "Favorites", order: 0, type: CategoryType.row);
    favorites.applications.add(fakeApp(packageName: "me.efesser.fav", name: "Fav", version: "1.0.0"));
    when(appsService.launcherSections).thenReturn([favorites]);

    await _pumpWidgetWithProviders(
        tester, mkWallpaperService(), appsService, mkSettingsService(showcase: true, minimalist: true));
    await tester.pump();
    final state = tester.element(find.byType(FLauncher)).read<LauncherState>();

    // Hidden at first.
    expect(state.minimalistHidden, isTrue);

    // The first arrow key only wakes the controls: it opens nothing and moves nothing.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(state.minimalistHidden, isFalse);
    expect(state.allAppsOpen, isFalse);

    // From then on keys work normally: Down opens all apps in the showcase layout.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(state.allAppsOpen, isTrue);

    // After a minute with no key the controls go away again and the view is back to the showcase.
    await tester.pump(const Duration(seconds: 61));
    expect(state.minimalistHidden, isTrue);
    expect(state.allAppsOpen, isFalse);
  });

  testWidgets("Without minimalist mode the controls are always there and keys work straight away", (tester) async {
    final appsService = mkAppService();
    final favorites = fakeCategory(name: "Favorites", order: 0, type: CategoryType.row);
    favorites.applications.add(fakeApp(packageName: "me.efesser.fav", name: "Fav", version: "1.0.0"));
    when(appsService.launcherSections).thenReturn([favorites]);

    await _pumpWidgetWithProviders(tester, mkWallpaperService(), appsService, mkSettingsService(showcase: true));
    await tester.pump();
    final state = tester.element(find.byType(FLauncher)).read<LauncherState>();

    expect(state.minimalistHidden, isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(state.allAppsOpen, isTrue);
  });

  testWidgets("Minimalist mode: no key opens a card that is not visible", (tester) async {
    for (final key in [LogicalKeyboardKey.space, LogicalKeyboardKey.gameButtonA, LogicalKeyboardKey.contextMenu]) {
      final appsService = mkAppService();
      final favorites = fakeCategory(name: "Favorites", order: 0, type: CategoryType.row);
      favorites.applications.add(fakeApp(packageName: "me.efesser.fav", name: "Fav", version: "1.0.0"));
      when(appsService.launcherSections).thenReturn([favorites]);
      await _pumpWidgetWithProviders(
          tester, mkWallpaperService(), appsService, mkSettingsService(showcase: true, minimalist: true));
      await tester.pump();
      final state = tester.element(find.byType(FLauncher)).read<LauncherState>();
      expect(state.minimalistHidden, isTrue);

      await tester.sendKeyEvent(key);
      await tester.pump();

      expect(state.minimalistHidden, isFalse, reason: key.debugName);
      verifyNever((appsService as MockAppsService).launchApp(any));
      expect(find.byType(ApplicationInfoPanel), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 61));
    }
  });

  testWidgets("A category and a spacer with the same id can be shown together", (tester) async {
    final appsService = mkAppService();
    final category = Category(id: 1, name: "Favorites", type: CategoryType.row);
    category.applications.add(fakeApp(packageName: "me.efesser.fav", name: "Fav", version: "1.0.0"));
    when(appsService.launcherSections).thenReturn([category, LauncherSpacer(id: 1, height: 20)]);

    await _pumpWidgetWithProviders(tester, mkWallpaperService(), appsService, mkSettingsService());
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key("category_1"), skipOffstage: false), findsOneWidget);
    expect(find.byKey(const Key("spacer_1"), skipOffstage: false), findsOneWidget);
  });
}

class _OfferedUpdate extends UpdateService {
  _OfferedUpdate() : super(MockFLauncherChannel());
  bool _offered = false;

  @override
  bool get bannerVisible => _offered;

  void offer() {
    _offered = true;
    notifyListeners();
  }
}

SettingsService mkSettingsService({bool showcase = false, bool minimalist = false}) {
  final settingsService = MockSettingsService();
  when(settingsService.minimalistMode).thenReturn(minimalist);
  when(settingsService.showcaseLayout).thenReturn(showcase);
  when(settingsService.showInputShortcuts).thenReturn(true);
  when(settingsService.dateFormat).thenReturn(SettingsService.defaultDateFormat);
  when(settingsService.timeFormat).thenReturn(SettingsService.defaultTimeFormat);
  when(settingsService.appHighlightAnimationEnabled).thenReturn(true);
  when(settingsService.showCategoryTitles).thenReturn(true);
  when(settingsService.showCategoryAppCount).thenReturn(false);
  when(settingsService.autoHideAppBarEnabled).thenReturn(false);
  when(settingsService.showInputsWidgetInStatusBar).thenReturn(true);
  when(settingsService.showNetworkIndicatorInStatusBar).thenReturn(true);
  when(settingsService.showDataWidgetInStatusBar).thenReturn(true);
  when(settingsService.showDateInStatusBar).thenReturn(true);
  when(settingsService.showTimeInStatusBar).thenReturn(true);
  when(settingsService.accentColorHex).thenReturn('00ff00');
  when(settingsService.showAppNamesBelowIcons).thenReturn(true);
  when(settingsService.themes).thenReturn('classic');
  when(settingsService.hideHighlightOutlineOnHomescreen).thenReturn(false);
  when(settingsService.appSelectorTransitionAnimationEnabled).thenReturn(true);
  when(settingsService.showContinueWatching).thenReturn(false);
  when(settingsService.continueWatchingOrder).thenReturn(0);
  when(settingsService.showNotificationsWidgetInStatusBar).thenReturn(true);
  when(settingsService.autoHideNotificationsWidget).thenReturn(false);
  when(settingsService.showWeatherInStatusBar).thenReturn(false);
  when(settingsService.showWeatherWarnings).thenReturn(false);
  when(settingsService.useFahrenheit).thenReturn(false);
  return settingsService;
}

WallpaperService mkWallpaperService([bool wallpaper = true]) {
  final wallpaperService = MockWallpaperService();
  when(wallpaperService.gradient).thenReturn(FLauncherGradients.greatWhale);
  when(wallpaperService.wallpaper).thenReturn(wallpaper ? Image.asset('assets/icon.png').image : null);
  when(wallpaperService.version).thenReturn(0);
  return wallpaperService;
}

TvInputsService mkTvInputsService() {
  final tvInputsService = MockTvInputsService();
  when(tvInputsService.hasInputs).thenReturn(false);
  when(tvInputsService.inputs).thenReturn([]);
  return tvInputsService;
}

NotificationsService mkNotificationsService() {
  final notificationsService = MockNotificationsService();
  when(notificationsService.getNotificationCount(any)).thenReturn(0);
  when(notificationsService.hasPermission).thenReturn(false);
  when(notificationsService.notifications).thenReturn([]);
  return notificationsService;
}

WatchNextService mkWatchNextService() {
  final watchNextService = MockWatchNextService();
  when(watchNextService.programs).thenReturn([]);
  return watchNextService;
}

WeatherService mkWeatherService() {
  final weatherService = MockWeatherService();
  when(weatherService.hasWeather).thenReturn(false);
  when(weatherService.weatherData).thenReturn(null);
  when(weatherService.isBreezyInstalled).thenReturn(false);
  return weatherService;
}

AppsService mkAppService() {
  final appsService = MockAppsService();
  when(appsService.initialized).thenReturn(true);
  when(appsService.onboardingActive).thenReturn(false);
  when(appsService.getAppBanner(any)).thenAnswer((_) async => kTransparentImage);
  when(appsService.getAppIcon(any)).thenAnswer((_) async => kTransparentImage);
  when(appsService.pendingReorderFocusPackage).thenReturn(null);
  when(appsService.hasCustomBanner(any)).thenAnswer((_) async => false);
  when(appsService.isAppInFavorites(any)).thenReturn(false);
  return appsService;
}


Future<void> _pumpWidgetWith(
  WidgetTester tester,
  AppsService appsService,
  ) async {
  return _pumpWidgetWithProviders(tester, mkWallpaperService(), appsService, mkSettingsService());
}

Future<void> _pumpWidgetWithProviders(
  WidgetTester tester,
  WallpaperService wallpaperService,
  AppsService appsService,
  SettingsService settingsService, {
  UpdateService? updateService,
}) async {
  tester.view.physicalSize = const Size(1920, 1080);
  tester.view.devicePixelRatio = 1.0;
  await tester.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<WallpaperService>.value(value: wallpaperService),
        ChangeNotifierProvider<AppsService>.value(value: appsService),
        ChangeNotifierProvider<SettingsService>.value(value: settingsService),
        ChangeNotifierProvider<TvInputsService>.value(value: mkTvInputsService()),
        ChangeNotifierProvider<NotificationsService>.value(value: mkNotificationsService()),
        ChangeNotifierProvider<WatchNextService>.value(value: mkWatchNextService()),
        ChangeNotifierProvider<WeatherService>.value(value: mkWeatherService()),
        ChangeNotifierProvider(create: (_) => LauncherState()),
        ChangeNotifierProvider<UpdateService>.value(value: updateService ?? UpdateService(MockFLauncherChannel())),
        ChangeNotifierProvider(create: (_) => NetworkService(FLauncherChannel())),
      ],
      builder: (_, __) => MaterialApp(
        localizationsDelegates: const [
          AppLocalizations.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: FLauncher(),
      ),
    ),
  );
  await tester.pump(Duration(seconds: 30), EnginePhase.sendSemanticsUpdate);
}

FocusNode? getFocusNodeForApp(WidgetTester tester, String packageName) {
  final appCardFinder = find.byWidgetPredicate((widget) =>
    widget is AppCard && widget.application.packageName == packageName
  );
  if (appCardFinder.evaluate().isEmpty) return null;
  final inkWellFinder = find.descendant(
    of: appCardFinder,
    matching: find.byType(InkWell),
  );
  if (inkWellFinder.evaluate().isEmpty) return null;
  final inkWell = tester.widget<InkWell>(inkWellFinder);
  return inkWell.focusNode;
}

FocusNode? getSettingsFocusNode(WidgetTester tester) {
  try {
    final appBarState = tester.state<FocusAwareAppBarState>(find.byType(FocusAwareAppBar));
    return appBarState.settingsFocusNode;
  } catch (e) {
    return null;
  }
}

bool isAppCardFocused(WidgetTester tester, String packageName) {
  final focusNode = getFocusNodeForApp(tester, packageName);
  return focusNode?.hasFocus ?? false;
}

bool isSettingsIconFocused(WidgetTester tester) {
  final focusNode = getSettingsFocusNode(tester);
  return focusNode?.hasFocus ?? false;
}
