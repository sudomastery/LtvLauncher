import 'dart:async';

import 'package:flauncher/providers/tv_inputs_service.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mockito/mockito.dart';

import '../mocks.mocks.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('inputs that appear after the launcher started are picked up', () async {
    final channel = MockFLauncherChannel();
    final changes = StreamController<void>();
    final cable = {'id': 'hdmi1', 'label': 'HDMI 1', 'type': 1007};
    var inputs = <Map<dynamic, dynamic>>[];
    when(channel.getTvInputs()).thenAnswer((_) async => inputs);
    when(channel.addTvInputsChangedListener(any)).thenAnswer((invocation) {
      final listener = invocation.positionalArguments[0] as void Function();
      return changes.stream.listen((_) => listener());
    });

    final service = TvInputsService(channel);
    var notified = 0;
    service.addListener(() => notified++);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(service.inputs, isEmpty);

    inputs = [cable];
    notified = 0;
    changes.add(null);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(service.inputs.map((input) => input.label), ['HDMI 1']);
    expect(notified, 1);

    // Coming back to the launcher asks again, and says nothing when nothing changed.
    inputs = [Map.of(cable)];
    service.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(notified, 1);

    service.dispose();
    expect(changes.hasListener, isFalse);
    await changes.close();
  });
}
