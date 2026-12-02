import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:protoolbag_core/protoolbag_core.dart';

class _FakeBackend implements SecureScreenBackend {
  final calls = <String>[];
  @override
  Future<void> secureOn() async => calls.add('on');
  @override
  Future<void> secureOff() async => calls.add('off');
  @override
  Future<void> blurOn() async => calls.add('blur');
}

void main() {
  group('DeviceIntegrity', () {
    test('clean device: no warning, no event', () async {
      final events = <List<String>>[];
      final d = DeviceIntegrity(
        runChecks: () async => const [],
        reporter: events.add,
        supportedPlatform: () => true,
      );
      final r = await d.run();
      expect(r.compromised, isFalse);
      expect(d.showWarning.value, isFalse);
      expect(events, isEmpty);
    });

    test('rooted device: warning shown, ONE event with check names only, never blocks', () async {
      final events = <List<String>>[];
      var runs = 0;
      final d = DeviceIntegrity(
        runChecks: () async {
          runs++;
          return ['su_binary', 'test_keys'];
        },
        reporter: events.add,
        supportedPlatform: () => true,
      );
      final r1 = await d.run();
      final r2 = await d.run(); // once per session
      expect(identical(r1, r2), isTrue);
      expect(runs, 1);
      expect(r1.compromised, isTrue);
      expect(d.showWarning.value, isTrue);
      expect(events, [
        ['su_binary', 'test_keys']
      ]);
      d.dismiss();
      expect(d.showWarning.value, isFalse);
    });

    test('probe errors and unsupported platforms are treated as "nothing found"', () async {
      final a = DeviceIntegrity(
        runChecks: () async => throw StateError('no channel'),
        reporter: (_) => fail('must not report'),
        supportedPlatform: () => true,
      );
      expect((await a.run()).compromised, isFalse);
      final b = DeviceIntegrity(
        runChecks: () async => ['su_binary'],
        reporter: (_) => fail('must not report'),
        supportedPlatform: () => false,
      );
      expect((await b.run()).compromised, isFalse);
    });

    test('a throwing reporter does not break the check', () async {
      final d = DeviceIntegrity(
        runChecks: () async => ['jailbreak_files'],
        reporter: (_) => throw StateError('down'),
        supportedPlatform: () => true,
      );
      expect((await d.run()).compromised, isTrue);
      expect(d.showWarning.value, isTrue);
    });

    testWidgets('banner appears over the child, is dismissible, child state survives', (tester) async {
      final d = DeviceIntegrity(
        runChecks: () async => ['su_binary'],
        reporter: (_) {},
        supportedPlatform: () => true,
      );
      final key = GlobalKey<_CounterState>();
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: DeviceIntegrityBanner(integrity: d, child: _Counter(key: key)),
        ),
      ));
      key.currentState!.bump();
      await tester.pump();
      expect(find.text('Dismiss'), findsNothing);

      await d.run();
      await tester.pump();
      expect(find.textContaining('rooted or jailbroken'), findsOneWidget);
      expect(key.currentState!.count, 1, reason: 'child state must survive the banner');
      expect(find.text('count 1'), findsOneWidget);

      await tester.tap(find.text('Dismiss'));
      await tester.pump();
      expect(find.textContaining('rooted or jailbroken'), findsNothing);
      expect(key.currentState!.count, 1);
    });
  });

  group('SecureScreen', () {
    late _FakeBackend fake;
    setUp(() {
      fake = _FakeBackend();
      SecureScreen.resetForTest();
      SecureScreen.backend = fake;
      SecureScreen.isAndroid = () => true;
      SecureScreen.isIOS = () => false;
    });

    test('Android: FLAG_SECURE is reference counted', () async {
      await SecureScreen.acquire();
      await SecureScreen.acquire();
      expect(fake.calls, ['on']);
      await SecureScreen.release();
      expect(fake.calls, ['on']);
      await SecureScreen.release();
      expect(fake.calls, ['on', 'off']);
      await SecureScreen.release(); // extra release is harmless
      expect(SecureScreen.holders, 0);
    });

    test('iOS: blur installed once, no FLAG_SECURE calls', () async {
      SecureScreen.isAndroid = () => false;
      SecureScreen.isIOS = () => true;
      await SecureScreen.installAppSwitcherBlur();
      await SecureScreen.installAppSwitcherBlur();
      await SecureScreen.acquire();
      expect(fake.calls, ['blur']);
    });

    test('Android: the blur call is skipped', () async {
      await SecureScreen.installAppSwitcherBlur();
      expect(fake.calls, isEmpty);
    });

    testWidgets('SecureScreenGuard holds the flag while in the tree and can be toggled',
        (tester) async {
      await tester.pumpWidget(const SecureScreenGuard(child: SizedBox()));
      expect(fake.calls, ['on']);
      await tester.pumpWidget(const SecureScreenGuard(enabled: false, child: SizedBox()));
      expect(fake.calls, ['on', 'off']);
      await tester.pumpWidget(const SecureScreenGuard(child: SizedBox()));
      expect(fake.calls, ['on', 'off', 'on']);
      await tester.pumpWidget(const SizedBox());
      expect(fake.calls, ['on', 'off', 'on', 'off']);
    });

    test('a failing backend never throws', () async {
      SecureScreen.backend = _ThrowingBackend();
      await SecureScreen.acquire();
      await SecureScreen.release();
      SecureScreen.isIOS = () => true;
      await SecureScreen.installAppSwitcherBlur();
    });
  });
}

class _ThrowingBackend implements SecureScreenBackend {
  @override
  Future<void> secureOn() async => throw StateError('x');
  @override
  Future<void> secureOff() async => throw StateError('x');
  @override
  Future<void> blurOn() async => throw StateError('x');
}

class _Counter extends StatefulWidget {
  const _Counter({super.key});
  @override
  State<_Counter> createState() => _CounterState();
}

class _CounterState extends State<_Counter> {
  int count = 0;
  void bump() => setState(() => count++);
  @override
  Widget build(BuildContext context) => Text('count $count');
}
