import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:needtodo/model.dart';
import 'package:needtodo/ui/planner_math.dart';
import 'package:needtodo/ui/schedule.dart';

void main() {
  test(
    'every ten minute cell is available, including midnight and reverse spans',
    () {
      expect(rangeBetween(143, 0), (start: 0, end: 1440));
      expect(rangeBetween(143, 143), (start: 1430, end: 1440));
      for (var i = 0; i < 144; i++) {
        final hit = slotAt(i * 18 + 9, 2592);
        expect(rangeBetween(hit, hit), (start: 10 * i, end: 10 * i + 10));
      }
      expect(slotAt(-15, 2592), 0);
      expect(slotAt(3600, 2592), 143);
    },
  );
  test(
    'overlaps only count once and the last card remains inside the grid',
    () {
      final tasks = [
        Todo(date: '2026-12-17', title: 'A', startMinute: 500, endMinute: 600),
        Todo(date: '2026-12-17', title: 'B', startMinute: 550, endMinute: 650),
        Todo(
          date: '2026-12-17',
          title: 'C',
          startMinute: 1430,
          endMinute: 1440,
        ),
      ];
      expect(occupiedMinutes(tasks), 160);
      final boxes = AppointmentBox.arrange(tasks, 2592);
      expect(boxes.first.columns, 2);
      expect(boxes[1].column, 1);
      expect(boxes.last.columns, 1);
      expect(boxes.last.bottom, 2592);
    },
  );

  testWidgets(
    'mouse, touch, reverse selection and the final row create exact ranges',
    (tester) async {
      final result = <DayRange>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DayTimeline(
              appearance: Appearance(),
              tasks: const [],
              edit: (_) {},
              toggle: (_) {},
              create: (a, b) => result.add((start: a, end: b)),
              currentTime: DateTime(2026, 12, 17),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final grid = find.byKey(const ValueKey('planner-grid'));
      final first = tester.getTopLeft(grid) + const Offset(145, 9);
      await tester.tapAt(first);
      await tester.pump();
      expect(result.last, (start: 0, end: 10));
      final mouse = await tester.startGesture(
        first + const Offset(0, 90),
        kind: PointerDeviceKind.mouse,
      );
      await mouse.moveBy(const Offset(0, -54));
      await tester.pump();
      await mouse.up();
      await tester.pump();
      expect(result.last, (start: 20, end: 60));
      final touch = await tester.startGesture(first + const Offset(0, 54));
      await tester.pump(const Duration(milliseconds: 620));
      await touch.moveBy(const Offset(0, 90));
      expect(tester.getTopLeft(grid) + const Offset(145, 9), first);
      await touch.up();
      await tester.pump();
      expect(result.last, (start: 30, end: 90));
      final strip = tester.getRect(
        find.byKey(const ValueKey('planner-overview')),
      );
      await tester.tapAt(strip.centerRight - const Offset(3, 0));
      await tester.pumpAndSettle();
      await tester.tapAt(tester.getBottomLeft(grid) + const Offset(154, -8));
      expect(result.last, (start: 1430, end: 1440));
      expect(result.length, 4);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'choose two non-adjacent cards, confirm the gap and split the result',
    (tester) async {
      final a = Todo(
        date: '2026-12-17',
        title: '早餐',
        startMinute: 0,
        endMinute: 30,
      );
      final b = Todo(
        date: a.date,
        title: '出发',
        startMinute: 60,
        endMinute: 120,
      );
      final group = Todo(
        date: a.date,
        title: '组合',
        startMinute: 0,
        endMinute: 120,
        parts: [a, b],
      );
      List<Todo> result = [];
      Future<void> show(List<Todo> tasks) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: DayTimeline(
                appearance: Appearance(),
                tasks: tasks,
                edit: (_) {},
                toggle: (_) {},
                merge: (tasks) async {
                  result = tasks;
                },
                split: (t) async {
                  result = t.parts;
                },
                currentTime: DateTime(2026, 12, 17),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      Future<void> press(String label) async {
        await tester.tap(find.text(label).last);
        await tester.pumpAndSettle();
      }

      await show([a, b]);
      for (final label in ['多选', '早餐', '出发', '合并']) {
        await press(label);
      }
      expect(find.textContaining('30 分钟 的空档'), findsOneWidget);
      await press('合并');
      expect(result, [a, b]);
      result = [];
      await show([group]);
      for (final label in ['多选', '组合', '拆回', '拆回']) {
        await press(label);
      }
      expect(result, [a, b]);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
