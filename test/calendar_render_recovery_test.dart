import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:needtodo/platform_services.dart';

import 'memory_storage.dart';

class TestCalendar extends DesktopController {
  TestCalendar(super.storage) : super(calendar: true);
  @override
  Future<Rect> clamp(Rect r) async => r;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  setUp(() {
    m.setMockMethodCallHandler(
      const MethodChannel('window_manager'),
      (c) async => c.method.startsWith('is') ? false : null,
    );
    m.setMockMethodCallHandler(native, (c) async => null);
  });
  tearDown(() {
    m.setMockMethodCallHandler(const MethodChannel('window_manager'), null);
    m.setMockMethodCallHandler(native, null);
  });
  for (final mode in ['pending', 'fallback']) {
    test(
      'restart recovers $mode attachment without deleting calendar data',
      () async {
        final s = MemoryStorage();
        await s.write('window-calendar', {
          'locked': true,
          'embedded': true,
          'expanded': {'x': 50, 'y': 60, 'w': 800, 'h': 600},
        });
        await s.write('calendar-render', {mode: true});
        final d = TestCalendar(s);
        await d.initialize();
        expect(d.embedded, false);
        expect(d.locked, false);
        expect(d.expanded, const Rect.fromLTWH(50, 60, 800, 600));
        await d.close();
        d.dispose();
      },
    );
  }
  test(
    'ordinary-window entry overrides a previously confirmed desktop lock',
    () async {
      final s = MemoryStorage();
      await s.write('window-calendar', {'locked': true, 'embedded': true});
      await s.write('calendar-render', {'pending': false, 'fallback': false});
      final d = TestCalendar(s);
      await d.initialize(recoverCalendar: true);
      expect(d.embedded, false);
      expect(d.locked, false);
      expect(s.values['calendar-render']?['fallback'], true);
      await d.close();
      d.dispose();
    },
  );
  test('attachment marker is durable before native attach and stays pending until render confirmation', () async {
    final s = MemoryStorage();
    final d = TestCalendar(s);
    m.setMockMethodCallHandler(native, (c) async {
      if (c.method == 'embed' && c.arguments == true) {
        expect(s.values['calendar-render']!['pending'], true);
      }
      return null;
    });
    await d.attachCalendarSurface();
    expect(s.values['calendar-render']!['pending'], true);
    await d.recordCalendarRender(pending: false, fallback: false);
    expect(s.values['calendar-render']!['pending'], false);
    d.dispose();
  });
  test('failed attach records fallback and recovers editable window', () async {
    final s = MemoryStorage();
    final d = TestCalendar(s);
    m.setMockMethodCallHandler(native, (c) async {
      if (c.method == 'embed' && c.arguments == true) {
        throw PlatformException(code: 'desktop');
      }
      return null;
    });
    await d.setEmbedded(true);
    expect(s.values['calendar-render']!['fallback'], true);
    expect(d.embedded, false);
    expect(d.busy, false);
    d.dispose();
  });
}
