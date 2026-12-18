import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart' show kSecondaryMouseButton;
import 'package:flutter_test/flutter_test.dart';
import 'package:needtodo/model.dart';
import 'package:needtodo/ui/day_planner.dart';

const _photo =
    'data:image/png;base64,'
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk'
    '+A8AAQUBAScY42YAAAAASUVORK5CYII=';
final _grid = find.byKey(const ValueKey('activity-grid'));
final _input = find.byKey(const ValueKey('activity-input'));
Finder _cell(String id) => find.byKey(ValueKey('activity-cell-$id'));

Todo _group() {
  final first = Todo(
    id: 'reading',
    title: '读书',
    date: '2026-12-17',
    startMinute: 120,
    endMinute: 180,
    done: true,
    images: const [_photo],
  );
  final second = Todo(
    id: 'notes',
    title: '做笔记',
    date: first.date,
    startMinute: 240,
    endMinute: 360,
  );
  return Todo(
    id: 'study',
    title: '读书和笔记',
    date: first.date,
    category: '学习',
    startMinute: 120,
    endMinute: 360,
    images: first.images,
    parts: [first, second],
  );
}

class _Sheet {
  _Sheet(this.tester, [this.tasks = const []]);

  final WidgetTester tester;
  List<Todo> tasks;
  final saved = <Todo>[];
  final now = DateTime(2026, 12, 17, 0, 5);
  DateTime day = DateTime(2026, 12, 17);
  late StateSetter rebuild;

  Future<void> mount() async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(430, 900);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) {
              rebuild = setState;
              return DayTimeline(
                tasks: tasks.where((t) => t.date == dayKey(day)).toList(),
                appearance: Appearance(),
                selectedDate: day,
                currentTime: now,
                edit: (_) => fail('Expected inline editing'),
                toggle: (_) => fail('Unexpected completion toggle'),
                save: (task) async {
                  saved.add(task);
                  setState(() {
                    tasks = [
                      ...tasks.where((t) => t.id != task.id),
                      if (!task.deleted) task,
                    ];
                  });
                },
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(_grid, findsOneWidget);
  }

  double get rowHeight => tester.getSize(_grid).height / 144;

  Offset atRow(int row) {
    final bounds = tester.getRect(_grid);
    return Offset(
      bounds.left + bounds.width * .65,
      bounds.top + (row + .5) * rowHeight,
    );
  }

  Future<void> mouse(Offset from, {int rows = 0}) async {
    final gesture = await tester.startGesture(
      from,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump();
    if (rows != 0) {
      await gesture.moveBy(Offset(0, rowHeight * rows));
      await tester.pump();
    }
    await gesture.up();
    await tester.pumpAndSettle();
  }

  Future<void> submit(String title) async {
    expect(_input, findsOneWidget);
    await tester.enterText(_input, title);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(_input, findsNothing);
  }
}

void _expectDetails(Todo actual, Todo original) {
  expect(actual.id, original.id);
  expect(actual.date, original.date);
  expect(actual.created, original.created);
  expect(actual.category, original.category);
  expect(actual.done, original.done);
  expect(actual.images, [_photo]);
  expect(
    actual.parts.map((t) => t.toJson()).toList(),
    original.parts.map((t) => t.toJson()).toList(),
  );
}

void main() {
  testWidgets('dragging empty rows creates one timed activity on submit', (
    tester,
  ) async {
    final sheet = _Sheet(tester);
    await sheet.mount();
    await sheet.mouse(sheet.atRow(2), rows: 3);
    expect(sheet.saved, isEmpty);
    await sheet.submit('早餐');
    final task = sheet.saved.single;
    expect(task.title, '早餐');
    expect(task.scope, 'day');
    expect(task.date, '2026-12-17');
    expect((task.startMinute, task.endMinute), (20, 60));
    expect(_cell(task.id), findsOneWidget);
  });

  testWidgets('clicking a group edits its title in place and keeps its parts', (
    tester,
  ) async {
    final original = _group();
    final sheet = _Sheet(tester, [original]);
    await sheet.mount();
    await sheet.mouse(tester.getCenter(_cell(original.id)));
    expect(tester.widget<TextField>(_input).controller!.text, original.title);
    expect(sheet.saved, isEmpty);
    await sheet.submit('整理阅读笔记');
    final edited = sheet.saved.single;
    expect(edited.title, '整理阅读笔记');
    expect((edited.startMinute, edited.endMinute), (120, 360));
    _expectDetails(edited, original);
    expect(sheet.tasks, hasLength(1));
    expect(_cell(original.id), findsOneWidget);
  });

  testWidgets('dragging the middle moves both times and edges resize one end', (
    tester,
  ) async {
    final original = _group();
    final sheet = _Sheet(tester, [original]);
    await sheet.mount();
    final cell = _cell(original.id);

    void check(int commits, int start, int end) {
      expect(sheet.saved, hasLength(commits));
      final task = sheet.tasks.single;
      expect((task.startMinute, task.endMinute), (start, end));
      expect(task.title, original.title);
      _expectDetails(task, original);
      expect(_input, findsNothing);
    }

    await sheet.mouse(tester.getCenter(cell), rows: -6);
    check(1, 60, 300);
    final top = tester.getRect(cell).topCenter + const Offset(0, 2);
    await sheet.mouse(top, rows: 2);
    check(2, 80, 300);
    final bottom = tester.getRect(cell).bottomCenter - const Offset(0, 2);
    await sheet.mouse(bottom, rows: -3);
    check(3, 80, 270);
  });

  testWidgets('switching dates clears the selection before the next entry', (
    tester,
  ) async {
    final sheet = _Sheet(tester);
    await sheet.mount();
    await sheet.mouse(sheet.atRow(2), rows: 3);
    expect(_input, findsOneWidget);
    sheet.rebuild(() => sheet.day = DateTime(2026, 12, 18));
    await tester.pumpAndSettle();
    expect(_input, findsNothing);
    expect(sheet.saved, isEmpty);
    await sheet.mouse(sheet.atRow(5), rows: -2);
    await sheet.submit('晨读');
    final next = sheet.saved.single;
    expect(next.date, '2026-12-18');
    expect((next.startMinute, next.endMinute), (30, 60));
  });
  testWidgets(
    'releasing a drag outside the day clamps to midnight and cancel rolls back',
    (tester) async {
      final original = _group();
      final sheet = _Sheet(tester, [original]);
      await sheet.mount();
      final cell = _cell(original.id);
      final gesture = await tester.startGesture(
        tester.getCenter(cell),
        kind: PointerDeviceKind.mouse,
      );
      await gesture.moveBy(Offset(0, sheet.rowHeight * 8));
      await tester.pump();
      await gesture.cancel();
      await tester.pumpAndSettle();
      expect(sheet.saved, isEmpty);
      expect(_input, findsNothing);
      await sheet.mouse(tester.getCenter(cell), rows: -30);
      expect(sheet.saved.single.startMinute, 0);
      expect(sheet.saved.single.endMinute, 240);
      _expectDetails(sheet.saved.single, original);
    },
  );

  testWidgets('record edits retain color and never offer a completion button', (
    tester,
  ) async {
    final original = _group();
    final sheet = _Sheet(tester, [original]);
    await sheet.mount();
    await sheet.mouse(tester.getCenter(_cell(original.id)));
    await tester.enterText(_input, '读完第二章');
    await tester.tap(find.byTooltip('草绿'));
    await tester.pump();
    expect(find.byTooltip('标为完成'), findsNothing);
    await tester.tap(find.byTooltip('保存记录'));
    await tester.pumpAndSettle();
    final saved = sheet.saved.single;
    expect(saved.title, '读完第二章');
    expect(saved.done, isFalse);
    expect(Todo.fromJson(saved.toJson()).sheetColor, 3);
    expect(saved.images, original.images);
  });
  testWidgets(
    'a card can be removed and restored without entering the editor',
    (tester) async {
      final original = _group();
      final sheet = _Sheet(tester, [original]);
      await sheet.mount();
      await tester.tap(find.byTooltip('切换到时间轴'));
      await tester.pumpAndSettle();
      final card = find.byKey(ValueKey('timeline-event-${original.id}'));
      await tester.ensureVisible(card);
      await tester.pumpAndSettle();
      final press = await tester.startGesture(
        tester.getCenter(card),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await press.up();
      await tester.pumpAndSettle();
      expect(card, findsNothing);
      expect(sheet.saved.single.deleted, isTrue);
      expect(find.text('撤销'), findsOneWidget);
      await tester.tap(find.text('撤销'));
      await tester.pumpAndSettle();
      expect(card, findsOneWidget);
      expect(sheet.saved.last.toJson(), original.toJson());
      await tester.pumpWidget(const SizedBox());
    },
  );
}
