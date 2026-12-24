import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flauncher/flauncher_channel.dart';
import 'package:flauncher/models/tv_input.dart';

class TvInputsService extends ChangeNotifier with WidgetsBindingObserver {
  final FLauncherChannel _channel;
  List<TvInput> _inputs = [];
  bool _initialized = false;
  bool _disposed = false;
  StreamSubscription<dynamic>? _changes;

  TvInputsService(this._channel) {
    WidgetsBinding.instance.addObserver(this);
    // At boot the launcher can be up before the TV has registered its HDMI inputs.
    _changes = _channel.addTvInputsChangedListener(refreshInputs);
    _init();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // An input renamed in the TV settings is not always reported.
    if (state == AppLifecycleState.resumed) refreshInputs();
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    _changes?.cancel();
    super.dispose();
  }

  List<TvInput> get inputs => List.unmodifiable(_inputs);
  bool get hasInputs => _inputs.isNotEmpty;
  bool get initialized => _initialized;

  Future<void> _init() async {
    await refreshInputs();
    if (_disposed) return;
    _initialized = true;
    notifyListeners();
  }

  Future<void> refreshInputs() async {
    final List<Map<dynamic, dynamic>> rawInputs = await _channel.getTvInputs();
    if (_disposed) return;
    final inputs = rawInputs.map((map) => TvInput.fromMap(map)).toList();
    if (listEquals(inputs, _inputs)) return;
    _inputs = inputs;
    notifyListeners();
  }

  Future<bool> switchInput(String id) async {
    return await _channel.launchTvInput(id);
  }
}
