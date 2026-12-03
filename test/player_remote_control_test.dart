import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:loopi_web/services/player_remote_channel.dart';
import 'package:loopi_web/services/player_remote_control.dart';

class _RecordingHandler implements PlayerRemoteHandler {
  final List<PlayerRemoteCommand> received = <PlayerRemoteCommand>[];

  @override
  Future<void> handleRemoteCommand(PlayerRemoteCommand command) async {
    received.add(command);
  }
}

class _ThrowingHandler implements PlayerRemoteHandler {
  @override
  Future<void> handleRemoteCommand(PlayerRemoteCommand command) async {
    throw StateError('boom');
  }
}

void main() {
  tearDown(() {
    final probe = _RecordingHandler();
    PlayerRemoteControl.instance.attach(probe);
    PlayerRemoteControl.instance.detach(probe);
  });

  group('PlayerRemoteControl.parseCommand', () {
    test('maps canonical and alias payloads', () {
      expect(PlayerRemoteControl.parseCommand('play'), PlayerRemoteCommand.play);
      expect(PlayerRemoteControl.parseCommand('PAUSE'), PlayerRemoteCommand.pause);
      expect(
        PlayerRemoteControl.parseCommand('toggle_play_pause'),
        PlayerRemoteCommand.togglePlayPause,
      );
      expect(
        PlayerRemoteControl.parseCommand('play_pause'),
        PlayerRemoteCommand.togglePlayPause,
      );
      expect(
        PlayerRemoteControl.parseCommand('toggle'),
        PlayerRemoteCommand.togglePlayPause,
      );
      expect(
        PlayerRemoteControl.parseCommand('reloop_section'),
        PlayerRemoteCommand.reloopSection,
      );
      expect(
        PlayerRemoteControl.parseCommand('restart_section'),
        PlayerRemoteCommand.reloopSection,
      );
      expect(
        PlayerRemoteControl.parseCommand('next_section'),
        PlayerRemoteCommand.nextSection,
      );
      expect(
        PlayerRemoteControl.parseCommand('previous_section'),
        PlayerRemoteCommand.previousSection,
      );
      expect(
        PlayerRemoteControl.parseCommand('prev'),
        PlayerRemoteCommand.previousSection,
      );
    });

    test('rejects null empty and unknown payloads', () {
      expect(PlayerRemoteControl.parseCommand(null), isNull);
      expect(PlayerRemoteControl.parseCommand(''), isNull);
      expect(PlayerRemoteControl.parseCommand('   '), isNull);
      expect(PlayerRemoteControl.parseCommand('set_ab'), isNull);
      expect(PlayerRemoteControl.parseCommand('speed'), isNull);
    });
  });

  group('PlayerRemoteControl.dispatch', () {
    test('returns false when no handler is attached', () async {
      final probe = _RecordingHandler();
      PlayerRemoteControl.instance.attach(probe);
      PlayerRemoteControl.instance.detach(probe);

      final ok = await PlayerRemoteControl.instance.dispatch(
        PlayerRemoteCommand.play,
      );
      expect(ok, isFalse);
    });

    test('delivers to the active handler', () async {
      final handler = _RecordingHandler();
      PlayerRemoteControl.instance.attach(handler);

      final ok = await PlayerRemoteControl.instance.dispatch(
        PlayerRemoteCommand.nextSection,
      );

      expect(ok, isTrue);
      expect(handler.received, [PlayerRemoteCommand.nextSection]);
      PlayerRemoteControl.instance.detach(handler);
    });

    test('returns false when handler throws', () async {
      final handler = _ThrowingHandler();
      PlayerRemoteControl.instance.attach(handler);

      final ok = await PlayerRemoteControl.instance.dispatch(
        PlayerRemoteCommand.pause,
      );

      expect(ok, isFalse);
      PlayerRemoteControl.instance.detach(handler);
    });

    test('detach of a non-active handler does not clear the active one', () async {
      final active = _RecordingHandler();
      final other = _RecordingHandler();
      PlayerRemoteControl.instance.attach(active);
      PlayerRemoteControl.instance.detach(other);

      await PlayerRemoteControl.instance.dispatch(
        PlayerRemoteCommand.reloopSection,
      );

      expect(active.received, [PlayerRemoteCommand.reloopSection]);
      PlayerRemoteControl.instance.detach(active);
    });
  });

  group('PlayerRemoteChannelBridge', () {
    TestWidgetsFlutterBinding.ensureInitialized();

    const channel = MethodChannel(kPlayerRemoteChannelName);

    Future<Object?> invoke(MethodCall call) async {
      final completer = Completer<ByteData?>();
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
        kPlayerRemoteChannelName,
        channel.codec.encodeMethodCall(call),
        completer.complete,
      );
      final reply = await completer.future;
      if (reply == null) return null;
      return channel.codec.decodeEnvelope(reply);
    }

    test('command method dispatches parsed payload', () async {
      final handler = _RecordingHandler();
      PlayerRemoteControl.instance.attach(handler);
      PlayerRemoteChannelBridge.startListening();

      final handled = await invoke(
        const MethodCall('command', 'toggle_play_pause'),
      );

      expect(handled, isTrue);
      expect(handler.received, [PlayerRemoteCommand.togglePlayPause]);
      PlayerRemoteControl.instance.detach(handler);
    });

    test('unknown method returns false', () async {
      PlayerRemoteChannelBridge.startListening();
      final handled = await invoke(const MethodCall('noop', null));
      expect(handled, isFalse);
    });

    test('bad payload returns false', () async {
      PlayerRemoteChannelBridge.startListening();
      final handled = await invoke(const MethodCall('command', 'set_ab'));
      expect(handled, isFalse);
    });

    test('returns false when practice handler is inactive', () async {
      final probe = _RecordingHandler();
      PlayerRemoteControl.instance.attach(probe);
      PlayerRemoteControl.instance.detach(probe);
      PlayerRemoteChannelBridge.startListening();

      final handled = await invoke(const MethodCall('command', 'play'));
      expect(handled, isFalse);
    });
  });
}
