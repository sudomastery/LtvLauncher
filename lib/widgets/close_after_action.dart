import 'package:flutter/widgets.dart';

/// For panels and dialogs whose buttons do something and then close.
mixin CloseAfterAction<T extends StatefulWidget> on State<T> {
  bool _busy = false;

  /// Runs [action] and closes this route with [result]. Remotes make it easy to press OK twice, and a held OK
  /// repeats: any press while the first is still working is ignored, and so is one that finds the route already
  /// closed. Otherwise the second would also close what is underneath, down to an empty screen.
  Future<void> closeAfter(Future<void> Function() action, {Object? result}) async {
    if (_busy) return;
    _busy = true;
    final navigator = Navigator.of(context);
    final route = ModalRoute.of(context);
    try {
      await action();
    } finally {
      _busy = false;
    }
    if (navigator.mounted && (route == null || route.isCurrent)) navigator.pop(result);
  }
}
