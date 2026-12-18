import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:needtodo/app.dart';
import 'package:needtodo/model.dart';
import 'package:needtodo/store.dart';
import 'package:needtodo/ui/components.dart';
import 'package:needtodo/ui/planner_fields.dart';

import 'memory_storage.dart';

void main() {
  test('new intervals cover 144 ten-minute cells with an exclusive end', () {
    expect(plannerInterval(null, null), (540, 550));
    expect(plannerInterval(0, 1440), (0, 1440));
    expect(plannerInterval(1439, 1440), (1430, 1440));
    expect(plannerInterval(0, 0), (0, 10));
    expect(plannerInterval(600, 400), (600, 610));
    for (var start = 0; start < 1440; start += 10) {
      expect(plannerInterval(start, null), (start, start + 10));
    }
  });

  test('a portrait photo is saved upright, without its old metadata', () {
    final source = img.Image(width: 40, height: 20);
    source.exif.imageIfd.orientation = 6;
    final data = encodePlannerPhoto(img.encodeJpg(source));
    final bytes = base64Decode(data.split(',').last);
    final result = img.decodeJpg(bytes)!;
    expect(result.width, 20);
    expect(result.height, 40);
    expect(result.exif.imageIfd.hasOrientation, isFalse);
    expect(bytes.length, lessThanOrEqualTo(384 * 1024));
    expect(() => encodePlannerPhoto(Uint8List(0)), throwsA(isA<Exception>()));
    expect(() => encodePlannerPhoto(Uint8List(8388609)), throwsFormatException);
  });

  testWidgets(
    'photo changes preserve legacy times until a ten-minute slot is selected',
    (tester) async {
      final store = AppStore(MemoryStorage())
        ..local = true
        ..ready = true;
      final day = DateTime(2031, 6, 7);
      final photo = encodePlannerPhoto(
        img.encodePng(img.Image(width: 8, height: 8)),
      );
      final other = encodePlannerPhoto(
        img.encodePng(img.Image(width: 8, height: 6)),
      );
      final original = Todo(
        title: '分镜',
        date: dayKey(day),
        startMinute: 547,
        endMinute: 643,
        images: [photo],
      );
      store.document.tasks = [
        Todo(
          title: '合并的计划',
          date: dayKey(day),
          startMinute: 547,
          endMinute: 700,
          images: [photo, other],
          parts: [original],
        ),
      ];
      tester.view.physicalSize = const Size(340, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme(),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showPanel<bool>(
                  context,
                  '编辑日程',
                  TaskEditor(
                    task: store.document.tasks.single,
                    date: day,
                    scope: 'day',
                    appearance: Appearance(),
                    store: store,
                  ),
                ),
                child: const Text('编辑'),
              ),
            ),
          ),
        ),
      );
      Future<void> tap(Finder target) async {
        await tester.ensureVisible(target);
        await tester.pumpAndSettle();
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      final start = find.byKey(const ValueKey('planner-start'));
      final end = find.byKey(const ValueKey('planner-end'));
      await tap(find.text('编辑'));
      await tap(find.byTooltip('查看第 2 张图片'));
      expect(find.byType(InteractiveViewer), findsOneWidget);
      await tap(find.byTooltip('关闭预览'));
      await tap(find.byTooltip('移除第 1 张图片'));
      await tap(find.text('保存'));
      final saved = store.document.tasks.single;
      expect(saved.images, [other]);
      expect(saved.parts.single.images, [photo]);
      expect(saved.startMinute, 547);
      expect(saved.endMinute, 700);
      await tap(find.text('编辑'));
      await tap(start);
      await tap(find.byKey(const ValueKey('hour-23')));
      await tap(find.byKey(const ValueKey('minute-50')));
      expect(find.text('23:50'), findsOneWidget);
      expect(find.text('24:00'), findsOneWidget);
      await tap(end);
      expect(
        tester
            .widget<TextButton>(find.byKey(const ValueKey('minute-50')))
            .onPressed,
        isNull,
      );
      await tap(find.text('当天结束 · 24:00'));
      await tap(find.text('保存'));
      expect(store.document.tasks.single.startMinute, 1430);
      expect(store.document.tasks.single.endMinute, 1440);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await store.shutdown();
    },
  );
}
