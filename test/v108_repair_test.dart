import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:needtodo/platform_services.dart';

import 'memory_storage.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('directional note does not cover ball at edges, corners or negative monitors', () {
    for (final area in [
      const Rect.fromLTWH(0, 0, 1920, 1040),
      const Rect.fromLTWH(-1280, -200, 1280, 900),
      const Rect.fromLTWH(0, 0, 400, 600),
    ]) {
      for (final x in [area.left, area.center.dx - 34, area.right - 68]) {
        for (final y in [area.top, area.center.dy - 34, area.bottom - 68]) {
          final anchor = Rect.fromLTWH(x, y, 68, 68),
              layout = floatingNoteLayout(Rect.fromLTWH(x, y, 68, 68), area);
          final note = layout.note.shift(layout.bounds.topLeft);
          expect(note.overlaps(anchor), false);
          expect(note.width, greaterThan(0));
          expect(note.height, greaterThan(0));
          expect(note.left, greaterThanOrEqualTo(area.left));
          expect(note.right, lessThanOrEqualTo(area.right));
          expect(note.top, greaterThanOrEqualTo(area.top));
          expect(note.bottom, lessThanOrEqualTo(area.bottom));
          expect(layout.bounds.topLeft + layout.ballOffset, anchor.topLeft);
        }
      }
    }
  });
  test(
    'maximize restores normal bounds and viewport; focus does not expand ball',
    () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(native, (c) async {
        calls.add(c);
        return null;
      });
      messenger.setMockMethodCallHandler(
        const MethodChannel('window_manager'),
        (c) async {
          calls.add(c);
          if (c.method == 'getBounds') {
            return {'x': 40.0, 'y': 50.0, 'width': 430.0, 'height': 700.0};
          }
          return c.method.startsWith('is') ? false : null;
        },
      );
      final c = DesktopController(MemoryStorage(), calendar: false);
      await c.toggleMaximize();
      await c.toggleMaximize();
      expect(c.expanded, const Rect.fromLTWH(40, 50, 430, 700));
      expect(calls.where((c) => c.method == 'refreshLayout').length, 2);
      expect(
        calls.any(
          (c) => c.method == 'setBounds' && c.arguments['width'] == 430.0,
        ),
        true,
      );
      c.collapsed = true;
      c.onWindowFocus();
      expect(c.collapsed, true);
      c.dispose();
      messenger.setMockMethodCallHandler(native, null);
      messenger.setMockMethodCallHandler(
        const MethodChannel('window_manager'),
        null,
      );
    },
  );
}
