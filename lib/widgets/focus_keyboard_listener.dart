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

import 'package:flauncher/widgets/app_card_keys.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class FocusKeyboardListener extends StatefulWidget {
  final WidgetBuilder builder;
  final KeyEventResult Function(LogicalKeyboardKey)? onPressed;
  final KeyEventResult Function(LogicalKeyboardKey)? onLongPress;

  FocusKeyboardListener({
    Key? key,
    required this.builder,
    this.onPressed,
    this.onLongPress,
  }) : super(key: key);

  @override
  _FocusKeyboardListenerState createState() => _FocusKeyboardListenerState();
}

class _FocusKeyboardListenerState extends State<FocusKeyboardListener> {
  Timer? _longPressTimer;
  bool _longPressFired = false;
  int? _keyDownAt;

  /// The key of the press that started here. A key that went down somewhere else, such as on the button that
  /// just closed a panel, still sends its repeats and its release to whatever has the focus by then.
  LogicalKeyboardKey? _pressedKey;
  final Set<LogicalKeyboardKey> _handledKeys = {};
  DateTime? _lastDirectionalRepeat;

  @override
  void dispose() {
    _longPressTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Focus(
        canRequestFocus: false,
        onKeyEvent: (_, keyEvent) => _handleKey(context, keyEvent),
        onFocusChange: (hasFocus) {
          // The rest of the press goes to whatever has the focus now.
          if (!hasFocus) _forgetPress();
        },
        child: Builder(builder: widget.builder),
      );

  void _forgetPress() {
    _longPressTimer?.cancel();
    _longPressFired = false;
    _keyDownAt = null;
    _pressedKey = null;
  }

  static bool _opensSomething(LogicalKeyboardKey key) =>
      AppCardKeys.validationKeys.contains(key) ||
      AppCardKeys.longPressableKeys.contains(key) ||
      AppCardKeys.menuKeys.contains(key);

  KeyEventResult _handleKey(BuildContext context, KeyEvent keyEvent) {
    if (keyEvent is KeyRepeatEvent) {
      final key = keyEvent.logicalKey;
      if (key == LogicalKeyboardKey.arrowLeft ||
          key == LogicalKeyboardKey.arrowRight ||
          key == LogicalKeyboardKey.arrowUp ||
          key == LogicalKeyboardKey.arrowDown) {
        final now = DateTime.now();
        if (_lastDirectionalRepeat != null &&
            now.difference(_lastDirectionalRepeat!) < const Duration(milliseconds: 90)) {
          return KeyEventResult.handled;
        }
        _lastDirectionalRepeat = now;

        final result = widget.onPressed?.call(key) ?? KeyEventResult.ignored;
        if (result == KeyEventResult.handled) {
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      }
      if (_opensSomething(key)) return _keyHeldEvent(key);
    }

    switch (keyEvent.runtimeType) {
      case KeyDownEvent:
      case KeyRepeatEvent:
        return _keyDownEvent(context, keyEvent.logicalKey);
      case KeyUpEvent:
        return _keyUpEvent(context, keyEvent.logicalKey);
    }
    return KeyEventResult.handled;
  }

  /// A repeat never starts a press. It is consumed either way, or it would activate the card as a shortcut.
  KeyEventResult _keyHeldEvent(LogicalKeyboardKey key) {
    if (key == _pressedKey && _longPress() && !_longPressFired) {
      // The timer is late: a busy TV can deliver the repeats first.
      _longPressTimer?.cancel();
      _longPressFired = true;
      _keyDownAt = null;
      widget.onLongPress?.call(key);
    }
    return KeyEventResult.handled;
  }

  KeyEventResult _keyDownEvent(BuildContext context, LogicalKeyboardKey key) {
    // Menu or info key opens options immediately without waiting
    if (AppCardKeys.menuKeys.contains(key)) {
      _forgetPress();
      return widget.onLongPress?.call(key) ?? KeyEventResult.ignored;
    }

    if (!AppCardKeys.longPressableKeys.contains(key)) {
      final result = widget.onPressed?.call(key) ?? KeyEventResult.ignored;
      if (result == KeyEventResult.handled) {
        _handledKeys.add(key);
      }
      return result;
    }

    if (_keyDownAt == null) {
      _keyDownAt = DateTime.now().millisecondsSinceEpoch;
      _pressedKey = key;
      _longPressFired = false;
      _longPressTimer?.cancel();
      _longPressTimer = Timer(const Duration(milliseconds: 500), () {
        if (!mounted) return;
        if (_keyDownAt != null) {
          _longPressFired = true;
          _keyDownAt = null;
          widget.onLongPress?.call(key);
        }
      });
    }
    return KeyEventResult.handled;
  }

  KeyEventResult _keyUpEvent(BuildContext context, LogicalKeyboardKey key) {
    if (_handledKeys.remove(key)) {
      return KeyEventResult.handled;
    }
    if (key != _pressedKey) return KeyEventResult.ignored;
    final wasLongPress = _longPressFired;
    final wasPress = _keyDownAt != null;
    _forgetPress();
    if (wasLongPress) return KeyEventResult.handled;
    if (wasPress) return widget.onPressed?.call(key) ?? KeyEventResult.ignored;
    return KeyEventResult.ignored;
  }

  bool _longPress() => _keyDownAt != null && DateTime.now().millisecondsSinceEpoch - _keyDownAt! >= 500;
}
