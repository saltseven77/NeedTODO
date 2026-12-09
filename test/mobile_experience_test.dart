import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:needtodo/model.dart';
import 'package:needtodo/platform_services.dart';
import 'package:needtodo/user_message.dart';

import 'account_platform_test.dart' show AndroidNotifications;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  setUp(() => m.setMockMethodCallHandler(native, (c) async => null));
  tearDown(() => m.setMockMethodCallHandler(native, null));
  test(
    'checked tasks move last while time ordering remains within each group',
    () {
      final a = Todo(
        title: 'done',
        date: '2026-12-09',
        done: true,
        startMinute: 60,
      );
      final b = Todo(title: 'late', date: '2026-12-09', startMinute: 900);
      final c = Todo(title: 'early', date: '2026-12-09', startMinute: 120);
      expect(([a, b, c]..sort(compareTaskList)).map((t) => t.title), [
        'early',
        'late',
        'done',
      ]);
      expect(compareTaskTime(a, c), lessThan(0));
    },
  );
  test('TLS diagnostic is not displayed to users', () {
    final message = userMessage(
      const HandshakeException(
        'UNSUPPORTED_PROTOCOL /boringssl/handshake_client.cc:609',
      ),
    );
    expect(message, contains('安全连接'));
    expect(message, isNot(contains('boringssl')));
    expect(message, isNot(contains('UNSUPPORTED_PROTOCOL')));
  });
  test(
    'widget update is independent of notification initialization failure',
    () async {
      var updated = false;
      m.setMockMethodCallHandler(native, (c) async {
        updated = c.method == 'widgetUpdate';
        return null;
      });
      final fake = AndroidNotifications()..failFirstInitialize = true;
      final s = PlatformServices(notifications: fake, android: true);
      await s.publishWidget(Document());
      expect(updated, true);
      expect(fake.initializeCalls, 0);
      s.dispose();
    },
  );
  test(
    'Android keeps system schedule when a foreground reminder becomes due',
    () async {
      final fake = AndroidNotifications();
      final s = PlatformServices(notifications: fake, android: true);
      var foregroundCalls = 0;
      s.onReminder = (t, a) async {
        foregroundCalls++;
      };
      await s.publish(
        Document(
          tasks: [
            Todo(
              title: 'alarm',
              date: dayKey(DateTime.now()),
              reminder: DateTime.now().add(const Duration(milliseconds: 300)),
            ),
          ],
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(fake.pending.length, 1);
      expect(foregroundCalls, 0);
      s.dispose();
    },
  );
  test('Android schedules beyond iOS sixty reminder limit', () async {
    final fake = AndroidNotifications();
    final s = PlatformServices(notifications: fake, android: true);
    await s.publish(
      Document(
        tasks: List.generate(
          65,
          (i) => Todo(
            title: 'Task $i',
            date: '2026-12-09',
            reminder: DateTime.now().add(Duration(hours: 1, minutes: i)),
          ),
        ),
      ),
    );
    expect(fake.pending.length, 65);
    s.dispose();
  });
}
