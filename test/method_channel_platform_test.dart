import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:signalpost_flutter/src/platform/method_channel_platform.dart';
import 'package:signalpost_flutter/src/platform/platform.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const methods = MethodChannel('signalpost_flutter');
  const codec = StandardMethodCodec();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<MethodCall> calls;

  setUp(() {
    calls = [];
    messenger.setMockMethodCallHandler(methods, (call) async {
      calls.add(call);
      return switch (call.method) {
        'initialize' => {
          'platform': 'ios',
          'provider': 'apns',
          'osVersion': '18.1',
          'deviceModel': 'iPhone15,2',
          'appVersion': '1.2.0',
          'language': 'en-GB',
          'timezone': 'Europe/London',
          'country': 'GB',
          'permission': 'provisional',
          'token': 'abc',
        },
        'getPermission' => 'denied',
        'requestPermission' => 'granted',
        'canRequestPermission' => true,
        'openUrl' => (call.arguments as Map)['url'] != 'nope://x',
        _ => null,
      };
    });
  });

  tearDown(() => messenger.setMockMethodCallHandler(methods, null));

  test('decodes DeviceInfo from initialize', () async {
    final info = await MethodChannelPlatform().initialize();
    expect(calls.single.method, 'initialize');
    expect(
      [
        info.platform,
        info.provider,
        info.osVersion,
        info.deviceModel,
        info.appVersion,
      ],
      ['ios', 'apns', '18.1', 'iPhone15,2', '1.2.0'],
    );
    expect(
      [info.language, info.timezone, info.country, info.token],
      ['en-GB', 'Europe/London', 'GB', 'abc'],
    );
    expect(info.permission, PermissionStatus.provisional);
  });

  test('sends each method with the documented name and arguments', () async {
    final p = MethodChannelPlatform();
    expect(await p.getPermission(), PermissionStatus.denied);
    expect(
      await p.requestPermission(provisional: true, fallbackToSettings: false),
      PermissionStatus.granted,
    );
    expect(await p.canRequestPermission(), isTrue);
    await p.completeForegroundDisplay('h1', display: false);
    await p.displayNotification('h1');
    await p.clearAll();
    await p.removeNotification(7);
    await p.removeGroupedNotifications('payroll');
    await p.setReceiptTarget(
      const ReceiptTarget(
        apiUrl: 'https://push.test',
        clientKey: 'pk_test',
        deviceId: 'dev-1',
      ),
    );
    await p.setReceiptTarget(null);
    expect(
      [
        for (final c in calls) [c.method, c.arguments],
      ],
      [
        ['getPermission', null],
        [
          'requestPermission',
          {'provisional': true, 'fallbackToSettings': false},
        ],
        ['canRequestPermission', null],
        [
          'completeForegroundDisplay',
          {'handle': 'h1', 'display': false},
        ],
        [
          'displayNotification',
          {'handle': 'h1'},
        ],
        ['clearAll', null],
        [
          'removeNotification',
          {'id': 7},
        ],
        [
          'removeGroupedNotifications',
          {'group': 'payroll'},
        ],
        [
          'setReceiptTarget',
          {
            'apiUrl': 'https://push.test',
            'clientKey': 'pk_test',
            'deviceId': 'dev-1',
          },
        ],
        ['setReceiptTarget', null],
      ],
    );
  });

  test(
    'openUrl sends the url and target and returns whether it opened',
    () async {
      final p = MethodChannelPlatform();
      expect(await p.openUrl('https://example.com', inApp: true), isTrue);
      expect(await p.openUrl('nope://x', inApp: false), isFalse);
      expect(
        [for (final c in calls) c.arguments],
        [
          {'url': 'https://example.com', 'inApp': true},
          {'url': 'nope://x', 'inApp': false},
        ],
      );
    },
  );

  test(
    'decodes every event type from the event channel and skips unknown ones',
    () async {
      const channel = 'signalpost_flutter/events';
      messenger.setMockMessageHandler(channel, (message) async {
        final call = codec.decodeMethodCall(message);
        if (call.method != 'listen') return null;
        for (final e in [
          {'type': 'token', 'token': 'tok'},
          {'type': 'permission', 'permission': 'granted'},
          {
            'type': 'foreground',
            'handle': 'h9',
            'payload': {'format': 'apns', 'userInfo': <String, Object?>{}},
          },
          {
            'type': 'received',
            'payload': {'format': 'fcm', 'data': <String, Object?>{}},
          },
          {'type': 'from_the_future'},
          {
            'type': 'click',
            'actionId': 'approve',
            'payload': {'format': 'fcm', 'data': <String, Object?>{}},
          },
        ]) {
          await messenger.handlePlatformMessage(
            channel,
            codec.encodeSuccessEnvelope(e),
            (_) {},
          );
        }
        return codec.encodeSuccessEnvelope(null);
      });
      final events = <NativeEvent>[];
      final sub = MethodChannelPlatform().events.listen(events.add);
      await pumpEventQueue();
      await sub.cancel();
      messenger.setMockMessageHandler(channel, null);

      expect(events.map((e) => e.runtimeType), [
        TokenEvent,
        PermissionEvent,
        ForegroundEvent,
        ReceivedEvent,
        ClickEvent,
      ]);
      expect((events[0] as TokenEvent).token, 'tok');
      expect(
        (events[1] as PermissionEvent).permission,
        PermissionStatus.granted,
      );
      expect((events[2] as ForegroundEvent).handle, 'h9');
      expect((events[4] as ClickEvent).actionId, 'approve');
    },
  );
}
