import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:needtodo/platform_services.dart';

import 'memory_storage.dart';

class CanvasDesktop extends DesktopController {
  CanvasDesktop(super.storage) : super(calendar: false);
  @override
  Future<Rect> clamp(Rect r) async => r;
  @override
  Future<Rect> hoverWorkArea(Rect anchor) async =>
      const Rect.fromLTWH(0, 0, 1440, 900);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('window_manager');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];
  Rect root = const Rect.fromLTWH(400, 80, 430, 700);
  setUp(() {
    calls.clear();
    messenger.setMockMethodCallHandler(native, (c) async {
      calls.add(c);
      return null;
    });
    messenger.setMockMethodCallHandler(channel, (c) async {
      calls.add(c);
      if (c.method == 'getBounds') {
        return {
          'x': root.left,
          'y': root.top,
          'width': root.width,
          'height': root.height,
        };
      }
      if (c.method == 'setBounds') {
        root = Rect.fromLTWH(
          c.arguments['x'],
          c.arguments['y'],
          c.arguments['width'],
          c.arguments['height'],
        );
      }
      return c.method.startsWith('is') ? false : null;
    });
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(native, null);
    messenger.setMockMethodCallHandler(channel, null);
  });
  test(
    'hover open and close never resize or reposition the ball window',
    () async {
      final d = CanvasDesktop(MemoryStorage())..collapsed = true;
      await d.configureBallCanvas(const Rect.fromLTWH(1200, 800, 135, 68));
      expect(d.ball!.size, const Size(68, 68));
      final anchor = root.topLeft + d.noteBallOffset,
          canvas = root,
          offset = d.noteBallOffset;
      final gap = (d.notePanelRect.right - (offset.dx)).abs();
      expect(gap, 6);
      calls.clear();
      for (var i = 0; i < 10; i++) {
        await d.showBallNote(true);
        await d.showBallNote(false);
      }
      expect(
        calls.where(
          (c) => [
            'setBounds',
            'setSize',
            'setPosition',
            'show',
            'hide',
            'restore',
          ].contains(c.method),
        ),
        isEmpty,
      );
      expect(root, canvas);
      expect(d.noteBallOffset, offset);
      expect(root.topLeft + d.noteBallOffset, anchor);
      expect(d.ballInputRegions.length, 1);
      d.dispose();
    },
  );
  test(
    'saving ball canvas stores only actual ball anchor and fixed dimensions',
    () async {
      final d = CanvasDesktop(MemoryStorage())..collapsed = true;
      await d.configureBallCanvas(const Rect.fromLTWH(1200, 800, 135, 68));
      root = root.shift(const Offset(-50, -25));
      await d.saveNow();
      expect(d.ball, const Rect.fromLTWH(1150, 775, 68, 68));
      d.dispose();
    },
  );
  test(
    'hiding removes the taskbar entry and explicit opening restores it',
    () async {
      final d = CanvasDesktop(MemoryStorage());
      await d.hideToTray();
      final skip = calls.singleWhere((c) => c.method == 'setSkipTaskbar');
      expect(skip.arguments['isSkipTaskbar'], true);
      expect(
        calls.indexOf(skip),
        lessThan(calls.indexWhere((c) => c.method == 'hide')),
      );
      calls.clear();
      await d.expand();
      expect(
        calls.any(
          (c) =>
              c.method == 'setSkipTaskbar' &&
              c.arguments['isSkipTaskbar'] == false,
        ),
        true,
      );
      d.dispose();
    },
  );
}
