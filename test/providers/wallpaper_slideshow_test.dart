/*
 * Tests for the wallpaper slideshow (pictures read from <external files dir>/wallpapers).
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 */

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flauncher/providers/wallpaper_service.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

import '../mocks.mocks.dart';

class _FakePathProvider extends PathProviderPlatform with MockPlatformInterfaceMixin {
  final String documents;
  final String external;

  _FakePathProvider(this.documents, this.external);

  @override
  Future<String?> getApplicationDocumentsPath() async => documents;

  @override
  Future<String?> getExternalStoragePath() async => external;
}

// A valid 1x1 PNG.
final _png = base64Decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==");

Future<void> _waitFor(bool Function() condition) async {
  for (var i = 0; i < 100 && !condition(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory temp;
  late Directory folder;
  late MockSettingsService settings;
  late MockFLauncherChannel channel;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp("slideshow_test");
    final documents = await Directory("${temp.path}/documents").create();
    final external = await Directory("${temp.path}/external").create();
    folder = Directory("${external.path}/wallpapers");
    PathProviderPlatform.instance = _FakePathProvider(documents.path, external.path);
    settings = MockSettingsService();
    channel = MockFLauncherChannel();
    when(settings.timeBasedWallpaperEnabled).thenReturn(false);
    when(settings.wallpaperSlideshowMinutes).thenReturn(15);
    when(settings.gradientUuid).thenReturn(null);
  });

  tearDown(() async {
    await temp.delete(recursive: true);
  });

  test("creates the pictures folder and shows a built-in wallpaper, not black, when nothing is set up", () async {
    when(settings.wallpaperSlideshowEnabled).thenReturn(false);

    final service = WallpaperService(channel, settings);
    await _waitFor(() => folder.existsSync() && service.wallpaper != null);

    expect(folder.existsSync(), isTrue);
    expect(service.wallpaper, isNotNull);
    service.dispose();
  });

  test("an explicitly chosen gradient is respected and no built-in wallpaper is drawn over it", () async {
    when(settings.wallpaperSlideshowEnabled).thenReturn(false);
    when(settings.gradientUuid).thenReturn("some-gradient");

    final service = WallpaperService(channel, settings);
    await _waitFor(() => folder.existsSync());
    await Future<void>.delayed(const Duration(milliseconds: 200));

    expect(service.wallpaper, isNull);
    service.dispose();
  });

  test("shows a picture from the folder, ignores other files and moves on when rescanned", () async {
    when(settings.wallpaperSlideshowEnabled).thenReturn(true);
    await folder.create(recursive: true);
    for (final name in ["a.png", "b.PNG", "c.png"]) {
      await File("${folder.path}/$name").writeAsBytes(_png);
    }
    await File("${folder.path}/notes.txt").writeAsString("not a picture");

    final service = WallpaperService(channel, settings);
    await _waitFor(() => service.wallpaper != null);

    expect(service.wallpaper, isNotNull);
    expect(service.slideshowPictureCount, 3);
    expect(service.slideshowFolderPath, folder.path);

    final firstVersion = service.version;
    await service.rescanSlideshow();
    expect(service.version, greaterThan(firstVersion));
    service.dispose();
  });

  test("an empty folder with the slideshow on rotates the built-in wallpapers", () async {
    when(settings.wallpaperSlideshowEnabled).thenReturn(true);
    await folder.create(recursive: true);

    final service = WallpaperService(channel, settings);
    await _waitFor(() => service.wallpaper != null);

    expect(service.slideshowPictureCount, 0);
    expect(service.wallpaper, isNotNull);

    final firstVersion = service.version;
    await service.rescanSlideshow();
    expect(service.version, greaterThan(firstVersion));
    service.dispose();
  });

  test("day and night pictures win over the slideshow, and hand back when switched off", () async {
    when(settings.wallpaperSlideshowEnabled).thenReturn(true);
    when(settings.timeBasedWallpaperEnabled).thenReturn(true);
    await folder.create(recursive: true);
    await File("${folder.path}/a.png").writeAsBytes(_png);
    for (final name in ["wallpaper_day", "wallpaper_night"]) {
      await File("${temp.path}/documents/$name").writeAsBytes(_png);
    }
    String? shown(WallpaperService service) =>
        (((service.wallpaper as ResizeImage?)?.imageProvider) as FileImage?)?.file.path;

    final service = WallpaperService(channel, settings);
    await _waitFor(() => service.wallpaper != null);
    expect(shown(service), contains("wallpaper_"));

    when(settings.timeBasedWallpaperEnabled).thenReturn(false);
    (verify(settings.addListener(captureAny)).captured.first as void Function())();
    await _waitFor(() => shown(service)?.endsWith("a.png") ?? false);
    expect(shown(service), endsWith("a.png"));
    service.dispose();
  });

  test("the day and night check stops while another app is in front", () async {
    when(settings.wallpaperSlideshowEnabled).thenReturn(false);
    when(settings.timeBasedWallpaperEnabled).thenReturn(true);
    final checks = <Timer>[];

    await runZoned(() async {
      final service = WallpaperService(channel, settings);
      await _waitFor(() => checks.isNotEmpty);
      expect(checks.where((timer) => timer.isActive), hasLength(1));

      service.didChangeAppLifecycleState(AppLifecycleState.paused);
      expect(checks.where((timer) => timer.isActive), isEmpty);

      service.didChangeAppLifecycleState(AppLifecycleState.resumed);
      expect(checks.where((timer) => timer.isActive), hasLength(1));

      service.dispose();
      expect(checks.where((timer) => timer.isActive), isEmpty);
    }, zoneSpecification: ZoneSpecification(
      createPeriodicTimer: (self, parent, zone, period, f) {
        final timer = parent.createPeriodicTimer(zone, period, f);
        checks.add(timer);
        return timer;
      },
    ));
  });
}
