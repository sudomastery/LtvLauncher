/*
 * Tests for apps that are switched off, listings that fail, picture caching and starting apps.
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 */

import 'dart:async';
import 'dart:typed_data';

import 'package:flauncher/database.dart';
import 'package:flauncher/models/category.dart';
import 'package:flauncher/providers/apps_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../mocks.mocks.dart';

Map<String, dynamic> _app(String packageName, {bool sideloaded = false}) =>
    {'packageName': packageName, 'name': packageName, 'version': '1.0.0', 'sideloaded': sideloaded};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FLauncherDatabase database;
  late MockFLauncherChannel channel;
  late void Function(Map<String, dynamic>) emit;

  setUp(() {
    SharedPreferences.setMockInitialValues({'onboarding_completed': true});
    database = FLauncherDatabase.inMemory();
    channel = MockFLauncherChannel();
    when(channel.getApplicationIcon(any)).thenAnswer((_) async => Uint8List.fromList([1]));
    when(channel.getApplicationBanner(any)).thenAnswer((_) async => Uint8List(0));
    when(channel.launchApp(any)).thenAnswer((_) async {});
    when(channel.addAppsChangedListener(any)).thenAnswer((invocation) {
      emit = invocation.positionalArguments[0] as void Function(Map<String, dynamic>);
    });
  });

  tearDown(() => database.close());

  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 60));

  Future<AppsService> start(List<Map<String, dynamic>> listed) async {
    when(channel.getApplications()).thenAnswer((_) async => listed);
    final service = AppsService(channel, database);
    while (!service.initialized) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    await settle();
    return service;
  }

  Category section(AppsService service, String name) =>
      service.launcherSections.whereType<Category>().firstWhere((c) => c.name == name);
  List<String> packagesIn(AppsService service, String name) =>
      section(service, name).applications.map((a) => a.packageName).toList();

  test('an app that is switched off keeps its place and comes back to it', () async {
    final service = await start([_app('a'), _app('store'), _app('z')]);
    final favorites = section(service, 'Favorites');
    await service.addToCategory(service.getApp('store')!, favorites);

    // The next listing leaves the switched off app out, but the TV still has it.
    when(channel.getApplications()).thenAnswer((_) async => [_app('a'), _app('z')]);
    when(channel.getInstalledPackages(any)).thenAnswer((_) async => {'store'});
    await service.refreshState();
    expect(service.getApp('store'), isNull);
    expect(packagesIn(service, 'TV Apps'), ['a', 'z']);

    emit({'action': 'PACKAGE_CHANGED', 'activityInfo': _app('store')});
    await settle();
    expect(packagesIn(service, 'TV Apps'), ['a', 'store', 'z']);
    expect(packagesIn(service, 'Favorites'), ['store']);
  });

  test('switching an app off while the launcher runs hides it, switching it on brings it back', () async {
    final service = await start([_app('a'), _app('store'), _app('z')]);

    emit({'action': 'PACKAGE_DISABLED', 'packageName': 'store'});
    await settle();
    expect(packagesIn(service, 'TV Apps'), ['a', 'z']);

    emit({'action': 'PACKAGE_CHANGED', 'activityInfo': _app('store')});
    await settle();
    expect(packagesIn(service, 'TV Apps'), ['a', 'store', 'z']);
  });

  test('a listing that fails deletes nothing, a confirmed uninstall does', () async {
    final service = await start([_app('a'), _app('b')]);

    when(channel.getApplications()).thenAnswer((_) async => []);
    when(channel.getInstalledPackages(any)).thenAnswer((_) async => null);
    await service.refreshState();
    expect((await database.getApplications()).map((a) => a.packageName), unorderedEquals(['a', 'b']));

    when(channel.getApplications()).thenAnswer((_) async => [_app('a')]);
    when(channel.getInstalledPackages(any)).thenAnswer((_) async => <String>{});
    await service.refreshState();
    expect((await database.getApplications()).map((a) => a.packageName), ['a']);
  });

  test('deleting TV Apps moves its apps, hidden ones too, to another section', () async {
    final service = await start([_app('a'), _app('b'), _app('phone', sideloaded: true)]);
    await service.hideApplication(service.getApp('b')!);

    await service.deleteSection(section(service, 'TV Apps'));

    expect(packagesIn(service, 'Non-TV Apps'), containsAll(['a', 'phone']));
    expect(packagesIn(service, 'Non-TV Apps'), isNot(contains('b')));
    await service.showApplication(service.getApp('b')!);
    expect(packagesIn(service, 'Non-TV Apps'), contains('b'));
  });

  test('a missing banner is asked for once, and again after the app changed', () async {
    final service = await start([_app('a')]);

    final first = service.getAppBanner('a');
    expect(await first, isEmpty);
    expect(identical(service.getAppBanner('a'), first), isTrue);
    verify(channel.getApplicationBanner('a')).called(1);

    emit({'action': 'PACKAGE_CHANGED', 'activityInfo': _app('a')});
    await settle();
    expect(identical(service.getAppBanner('a'), first), isFalse);
  });

  test('starting an app moves it to the front of a Last Used section', () async {
    final service = await start([_app('a'), _app('b')]);
    await service.setCategorySort(section(service, 'TV Apps'), CategorySort.lastUsed);

    await service.launchApp(service.getApp('b')!);

    verify(channel.launchApp('b')).called(1);
    expect(packagesIn(service, 'TV Apps').first, 'b');
  });

  test('Optimize mode opens the app even when the TV never answers', () async {
    final service = await start([_app('a')]);
    final app = service.getApp('a')!;
    await runZoned(() async {
      when(channel.closeAllAppsExcept(any)).thenAnswer((_) => Completer<Map<String, dynamic>>().future);
      final result = await service.launchOptimized(app);
      expect(result['ok'], isFalse);
    }, zoneSpecification: ZoneSpecification(
      // Ten seconds pass at once.
      createTimer: (self, parent, zone, duration, f) => parent.createTimer(zone, Duration.zero, f),
    ));
    verify(channel.launchApp('a')).called(1);
  });

  test('choosing favorites keeps the ones the picker does not offer', () async {
    final service = await start([_app('a'), _app('b'), _app('com.android.tv.settings')]);
    final favorites = section(service, 'Favorites');
    await service.addToCategory(service.getApp('com.android.tv.settings')!, favorites);
    await service.addToCategory(service.getApp('a')!, favorites);

    await service.completeOnboarding([service.getApp('b')!]);

    expect(packagesIn(service, 'Favorites'), ['b', 'com.android.tv.settings']);
  });

  test('deleting a section keeps a switched off app that was only there', () async {
    final service = await start([_app('a'), _app('store')]);
    emit({'action': 'PACKAGE_DISABLED', 'packageName': 'store'});
    await settle();

    await service.deleteSection(section(service, 'TV Apps'));
    final fallback = section(service, 'Non-TV Apps');
    expect(fallback.applications.map((a) => a.packageName), isNot(contains('store')));
    final saved = (await database.getAppsCategories()).where((row) => row.appPackageName == 'store');
    expect(saved.map((row) => row.categoryId), [fallback.id]);

    emit({'action': 'PACKAGE_CHANGED', 'activityInfo': _app('store')});
    await settle();
    expect(packagesIn(service, 'Non-TV Apps'), contains('store'));
  });

  test('deleting the same section twice leaves the others alone', () async {
    final service = await start([_app('a')]);
    final before = service.launcherSections.length;
    final favorites = section(service, 'Favorites');

    await Future.wait([service.deleteSection(favorites), service.deleteSection(favorites)]);

    expect(service.launcherSections.length, before - 1);
    expect(service.launcherSections.whereType<Category>().map((c) => c.name), contains('TV Apps'));
  });

  test('a section can still be deleted after a refresh replaced the objects', () async {
    final service = await start([_app('a')]);
    final favorites = section(service, 'Favorites');
    await service.refreshState();

    await service.deleteSection(favorites);

    expect(service.launcherSections.whereType<Category>().map((c) => c.name), isNot(contains('Favorites')));
  });

  test('an app on a drive that is mounted late returns to its sections', () async {
    final service = await start([_app('a'), _app('usb'), _app('z')]);
    await service.addToCategory(service.getApp('usb')!, section(service, 'Favorites'));

    // Android 11 and newer say an app on an unmounted drive is not installed at all.
    when(channel.getApplications()).thenAnswer((_) async => [_app('a'), _app('z')]);
    when(channel.getInstalledPackages(any)).thenAnswer((_) async => <String>{});
    await service.refreshState();
    await service.refreshState();
    expect(service.getApp('usb'), isNull);

    emit({'action': 'PACKAGES_AVAILABLE', 'activitiesInfo': [_app('usb')]});
    await settle();
    expect(packagesIn(service, 'TV Apps'), ['a', 'usb', 'z']);
    expect(packagesIn(service, 'Favorites'), ['usb']);
    final saved = (await database.getAppsCategories()).where((row) => row.appPackageName == 'usb');
    expect(saved, hasLength(2));
  });

  test('an unknown app on a drive that is mounted late gets a section', () async {
    final service = await start([_app('a')]);

    emit({'action': 'PACKAGES_AVAILABLE', 'activitiesInfo': [_app('usb')]});
    await settle();

    expect(packagesIn(service, 'TV Apps'), contains('usb'));
  });

  test('pressing Done twice adds every favorite once', () async {
    final service = await start([_app('a'), _app('b')]);
    final chosen = [service.getApp('a')!, service.getApp('b')!];

    await Future.wait([service.completeOnboarding(chosen), service.completeOnboarding(chosen)]);

    expect(packagesIn(service, 'Favorites'), ['a', 'b']);
  });

  test('adding an app to a section twice at the same time shows it once', () async {
    final service = await start([_app('a')]);
    final favorites = section(service, 'Favorites');
    final app = service.getApp('a')!;

    await Future.wait([
      service.addAllToCategory([app], favorites),
      service.addAllToCategory([app], favorites),
    ]);

    expect(packagesIn(service, 'Favorites'), ['a']);
  });
}
