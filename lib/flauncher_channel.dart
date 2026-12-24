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

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class FLauncherChannel {
  static const _methodChannel = MethodChannel('me.efesser.flauncher/method');
  static const _appsEventChannel = EventChannel('me.efesser.flauncher/event_apps');
  static const _networkEventChannel = EventChannel('me.efesser.flauncher/event_network');
  static const _notificationsEventChannel = EventChannel('me.efesser.flauncher/event_notifications');
  static const _weatherEventChannel = EventChannel('me.efesser.flauncher/event_weather');
  static const _watchNextEventChannel = EventChannel('me.efesser.flauncher/event_watch_next');
  static const _tvInputsEventChannel = EventChannel('me.efesser.flauncher/event_tv_inputs');

  static void Function()? _homePressedHandler;

  /// Called when Home is pressed while the launcher is on screen (Android delivers that as a new
  /// intent, not a resume, so the lifecycle doesn't report it).
  void setHomePressedHandler(void Function() onHomePressed) {
    _homePressedHandler = onHomePressed;
    _methodChannel.setMethodCallHandler((call) async {
      if (call.method != 'homePressed') throw MissingPluginException('No Dart handler for ${call.method}');
      _homePressedHandler?.call();
    });
  }

  @visibleForTesting
  static bool get hasHomePressedHandler => _homePressedHandler != null;

  /// Removes [onHomePressed], unless another handler has replaced it since.
  void clearHomePressedHandler(void Function() onHomePressed) {
    if (!identical(_homePressedHandler, onHomePressed)) return;
    _homePressedHandler = null;
    _methodChannel.setMethodCallHandler(null);
  }

  Future<List<Map<dynamic, dynamic>>> getApplications() async {
    try {
      List<Map<dynamic, dynamic>>? applications = await _methodChannel.invokeListMethod("getApplications");
      return applications ?? const [];
    } catch (_) {
      return const [];
    }
  }

  /// The packages out of [packageNames] that are on the TV, including switched off ones. Null when the TV
  /// could not say, so callers do not mistake a failure for "uninstalled".
  Future<Set<String>?> getInstalledPackages(List<String> packageNames) async {
    try {
      final installed = await _methodChannel.invokeListMethod<String>("getInstalledPackages", packageNames);
      return installed?.toSet();
    } catch (_) {
      return null;
    }
  }

  Future<Uint8List> getApplicationBanner(String packageName) async {
    try {
      final Uint8List? bytes = await _methodChannel.invokeMethod("getApplicationBanner", packageName);
      return bytes ?? Uint8List(0);
    } catch (_) {
      return Uint8List(0);
    }
  }

  Future<Uint8List> getApplicationIcon(String packageName) async {
    try {
      final Uint8List? bytes = await _methodChannel.invokeMethod("getApplicationIcon", packageName);
      return bytes ?? Uint8List(0);
    } catch (_) {
      return Uint8List(0);
    }
  }

  /// Force closes one app. Returns {ok: bool, message: String}.
  Future<Map<String, dynamic>> forceStopApp(String packageName) async {
    final result = await _methodChannel.invokeMapMethod<String, dynamic>('forceStopApp', packageName);
    return result ?? {'ok': false, 'message': 'No answer from the system.'};
  }

  /// Optimize mode: force closes every other running app. Returns {ok, message, closed: List<String>}.
  Future<Map<String, dynamic>> closeAllAppsExcept(String packageName) async {
    final result = await _methodChannel.invokeMapMethod<String, dynamic>('closeAllAppsExcept', packageName);
    return result ?? {'ok': false, 'message': 'No answer from the system.', 'closed': <String>[]};
  }

  /// CPU architectures this device supports, best first (for example ["armeabi-v7a", "armeabi"]).
  Future<List<String>> getSupportedAbis() async =>
      (await _methodChannel.invokeListMethod<String>('getSupportedAbis')) ?? const <String>[];

  /// The folder update APKs are downloaded to (the only place [installUpdate] accepts a file from).
  Future<String> getUpdateDirectory() async =>
      (await _methodChannel.invokeMethod<String>('getUpdateDirectory')) ?? '';

  /// Installs a downloaded update over the running app. Returns {ok: bool, message: String}.
  Future<Map<String, dynamic>> installUpdate(String path, String sha256) async {
    final result = await _methodChannel.invokeMapMethod<String, dynamic>(
      'installUpdate',
      {'path': path, 'sha256': sha256},
    );
    return result ?? {'ok': false, 'message': 'No answer from the system.'};
  }

  /// True when the package is installed and enabled.
  Future<bool> isPackageEnabled(String packageName) async =>
      await _methodChannel.invokeMethod<bool>('isPackageEnabled', packageName) ?? false;

  /// Enables or disables an app from the launcher's approved list (see SelfAdb.java).
  /// Returns {ok: bool, message: String}.
  Future<Map<String, dynamic>> setPackageEnabled(String packageName, bool enabled) async {
    final result = await _methodChannel.invokeMapMethod<String, dynamic>(
      'setPackageEnabled',
      {'packageName': packageName, 'enabled': enabled},
    );
    return result ?? {'ok': false, 'message': 'No answer from the system.'};
  }

  Future<void> launchActivityFromAction(String action) async => await _methodChannel.invokeMethod('launchActivityFromAction', action);

  Future<void> launchApp(String packageName) async => await _methodChannel.invokeMethod('launchApp', packageName);

  Future<bool> openUrl(String url) async {
    try {
      final bool? success = await _methodChannel.invokeMethod("openUrl", url);
      return success ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> openSettings() async => await _methodChannel.invokeMethod('openSettings');

  Future<void> openAppInfo(String packageName) async => await _methodChannel.invokeMethod('openAppInfo', packageName);

  Future<void> uninstallApp(String packageName) async => await _methodChannel.invokeMethod('uninstallApp', packageName);

  Future<bool> isDefaultLauncher() async => await _methodChannel.invokeMethod('isDefaultLauncher');

  Future<bool> checkForGetContentAvailability() async =>
      await _methodChannel.invokeMethod("checkForGetContentAvailability");

  Future<Map<String, dynamic>> getActiveNetworkInformation() async {
    Map<dynamic, dynamic> map = await _methodChannel.invokeMethod("getActiveNetworkInformation");
    return map.cast<String, dynamic>();
  }

  Future<int> getDailyDataUsage() async {
    try {
      final int usage = await _methodChannel.invokeMethod("getDailyDataUsage");
      return usage;
    } on PlatformException catch (_) {
      return -1;
    }
  }

  Future<int> getWeeklyDataUsage() async {
    try {
      final int usage = await _methodChannel.invokeMethod("getWeeklyDataUsage");
      return usage;
    } on PlatformException catch (_) {
      return -1;
    }
  }

  Future<int> getMonthlyDataUsage() async {
    try {
      final int usage = await _methodChannel.invokeMethod("getMonthlyDataUsage");
      return usage;
    } on PlatformException catch (_) {
      return -1;
    }
  }

  Future<bool> checkUsageStatsPermission() async =>
      await _methodChannel.invokeMethod("checkUsageStatsPermission");

  Future<void> requestUsageStatsPermission() async =>
      await _methodChannel.invokeMethod("requestUsageStatsPermission");

  Future<void> openWifiSettings() async =>
      await _methodChannel.invokeMethod("openWifiSettings");

  Future<void> openVpnSettings() async {
    try {
      await _methodChannel.invokeMethod("openVpnSettings");
    } catch (_) {
      // Ignore error in non-Android or test environments
    }
  }

  Future<void> openDefaultLauncherSettings() async =>
      await _methodChannel.invokeMethod("openDefaultLauncherSettings");

  Future<void> startAmbientMode() async => await _methodChannel.invokeMethod("startAmbientMode");

  void addAppsChangedListener(void Function(Map<String, dynamic>) listener) =>
      _appsEventChannel.receiveBroadcastStream().listen((event) {
        Map<dynamic, dynamic> eventMap = event;
        listener(eventMap.cast<String, dynamic>());
      });

  void addNetworkChangedListener(void Function(Map<String, dynamic>) listener) =>
      _networkEventChannel.receiveBroadcastStream().listen((event) {
        Map<dynamic, dynamic> eventMap = event;
        listener(eventMap.cast<String, dynamic>());
      });

  Future<List<Map<dynamic, dynamic>>> getTvInputs() async {
    try {
      final List<dynamic> inputs = await _methodChannel.invokeMethod("getTvInputs");
      return inputs.cast<Map<dynamic, dynamic>>();
    } catch (_) {
      return [];
    }
  }

  /// Calls [listener] when the TV adds, removes or changes an input.
  StreamSubscription<dynamic> addTvInputsChangedListener(void Function() listener) =>
      _tvInputsEventChannel.receiveBroadcastStream().listen((_) => listener());

  Future<bool> launchTvInput(String inputId) async {
    try {
      final bool success = await _methodChannel.invokeMethod("launchTvInput", inputId);
      return success;
    } catch (_) {
      return false;
    }
  }

  Future<bool> checkNotificationListenerPermission() async =>
      await _methodChannel.invokeMethod("checkNotificationListenerPermission");

  Future<bool> requestNotificationListenerPermission() async {
    final bool? success = await _methodChannel.invokeMethod<bool>("requestNotificationListenerPermission");
    return success ?? false;
  }

  Future<bool> openAppNotificationSettings() async {
    final bool? success = await _methodChannel.invokeMethod<bool>("openAppNotificationSettings");
    return success ?? false;
  }

  Future<bool> checkOverlayPermission() async =>
      await _methodChannel.invokeMethod("checkOverlayPermission");

  Future<bool> requestOverlayPermission() async {
    final bool? success = await _methodChannel.invokeMethod<bool>("requestOverlayPermission");
    return success ?? false;
  }

  Future<bool> checkAccessibilityPermission() async =>
      await _methodChannel.invokeMethod("checkAccessibilityPermission");

  Future<bool> requestAccessibilityPermission() async {
    final bool? success = await _methodChannel.invokeMethod<bool>("requestAccessibilityPermission");
    return success ?? false;
  }

  /// The accessibility services that are switched on, as "package/class" names.
  Future<List<String>> getEnabledAccessibilityServices() async =>
      await _methodChannel.invokeListMethod<String>("getEnabledAccessibilityServices") ?? const [];

  /// Asks for access to the shared storage on Android 10 and older, where backups from an earlier install or from
  /// another TV cannot be read without it. Newer versions have no such permission; see [pickBackupFile].
  Future<bool> requestStorageAccess() async {
    try {
      return await _methodChannel.invokeMethod<bool>("requestStorageAccess") ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Lets the user choose a file with the TV's file manager. Returns the path of a copy the launcher can read, or
  /// null when nothing was chosen. Throws a [PlatformException] with code NO_PICKER when there is no such app.
  Future<String?> pickBackupFile() => _methodChannel.invokeMethod<String>("pickBackupFile");

  Future<List<Map<dynamic, dynamic>>> getActiveNotifications() async {
    try {
      final List<dynamic> list = await _methodChannel.invokeMethod("getActiveNotifications");
      return list.cast<Map<dynamic, dynamic>>();
    } catch (_) {
      return [];
    }
  }

  StreamSubscription addNotificationsChangedListener(void Function(List<Map<dynamic, dynamic>>) listener) =>
      _notificationsEventChannel.receiveBroadcastStream().listen((event) {
        final List<dynamic> eventList = event;
        listener(eventList.cast<Map<dynamic, dynamic>>());
      });

  Future<bool> dismissNotification(String key) async {
    try {
      final bool success = await _methodChannel.invokeMethod("dismissNotification", {"key": key});
      return success;
    } catch (_) {
      return false;
    }
  }

  Future<bool> dismissAllNotifications() async {
    try {
      final bool success = await _methodChannel.invokeMethod("dismissAllNotifications");
      return success;
    } catch (_) {
      return false;
    }
  }

  Future<List<Map<dynamic, dynamic>>> getWatchNextPrograms() async {
    try {
      final List<dynamic>? list = await _methodChannel.invokeMethod("getWatchNextPrograms");
      return list?.cast<Map<dynamic, dynamic>>() ?? [];
    } catch (_) {
      return [];
    }
  }

  Future<bool> launchWatchNextProgram(String intentUri) async {
    try {
      final bool success = await _methodChannel.invokeMethod("launchWatchNextProgram", {"intentUri": intentUri});
      return success;
    } catch (_) {
      return false;
    }
  }

  Future<bool> deleteWatchNextProgram(int id) async {
    try {
      final bool? success = await _methodChannel.invokeMethod<bool>("deleteWatchNextProgram", {"id": id});
      return success ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> checkWatchNextPermission() async {
    try {
      final bool? allowed = await _methodChannel.invokeMethod<bool>("checkWatchNextPermission");
      return allowed ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> requestWatchNextPermission() async {
    try {
      final bool? allowed = await _methodChannel.invokeMethod<bool>("requestWatchNextPermission");
      return allowed ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<String?> getLatestWeatherData() async {
    try {
      final String? json = await _methodChannel.invokeMethod("getLatestWeatherData");
      return json;
    } catch (_) {
      return null;
    }
  }

  Future<bool> isBreezyWeatherInstalled() async {
    try {
      final bool? installed = await _methodChannel.invokeMethod<bool>("isBreezyWeatherInstalled");
      return installed ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> openBreezyWeather() async {
    try {
      final bool? opened = await _methodChannel.invokeMethod<bool>("openBreezyWeather");
      return opened ?? false;
    } catch (_) {
      return false;
    }
  }

  StreamSubscription<dynamic> addWeatherChangedListener(void Function(dynamic) onEvent) =>
      _weatherEventChannel.receiveBroadcastStream().listen(onEvent);

  StreamSubscription<dynamic> addWatchNextChangedListener(void Function(dynamic) onEvent) =>
      _watchNextEventChannel.receiveBroadcastStream().listen(onEvent);
}
