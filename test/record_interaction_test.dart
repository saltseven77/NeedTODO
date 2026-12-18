import 'dart:convert';

import 'package:flutter/gestures.dart'
    show PointerDeviceKind, kSecondaryMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:needtodo/model.dart';
import 'package:needtodo/store.dart';
import 'package:needtodo/ui/day_planner.dart';

import 'memory_storage.dart';

const _photo =
    'data:image/png;base64,'
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk'
    '+A8AAQUBAScY42YAAAAASUVORK5CYII=';
final _day = DateTime(2026, 12, 18);
final _grid = find.byKey(const ValueKey('activity-grid'));
final _input = find.byKey(const ValueKey('activity-input'));
final _cell = find.byKey(const ValueKey('activity-cell-study'));

// Restrict matches to painted grid labels. Text in the editor or a snackbar
// cannot satisfy a preview assertion.
Finder _caption(String text) => find.descendant(
  of: _grid,
  matching: find.byWidgetPredicate((w) => w is Text && w.data == text),
);

Todo _study() => Todo(
  id: 'study',
  date: dayKey(_day),
  title: '阅读和摘录',
  startMinute: 120,
  endMinute: 360,
  captionSize: 18,
  captionColor: 0xff204982,
  images: const [_photo],
  sheetColor: 3,
  coverX: -.4,
  coverY: .6,
  parts: [
    Todo(
      id: 'a',
      date: dayKey(_day),
      title: '阅读',
      startMinute: 120,
      endMinute: 180,
      images: const [_photo],
    ),
    Todo(
      id: 'b',
      date: dayKey(_day),
      title: '摘录',
      startMinute: 240,
      endMinute: 360,
    ),
  ],
);

class _Sheet {
  _Sheet(this.tester);
  final WidgetTester tester;
  final store = AppStore(MemoryStorage())
    ..local = true
    ..ready = true;
  final writes = <Todo>[];

  Future<void> mount() async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(430, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await store.enterLocal();
    await store.saveRecord(_study());
    await store.saveRecord(
      Todo(
        id: 'lunch',
        date: dayKey(_day),
        title: '午餐',
        startMinute: 720,
        endMinute: 780,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => DayTimeline(
              tasks: store.recordsFor(_day),
              selectedDate: _day,
              currentTime: _day,
              appearance: Appearance(),
              edit: (_) => fail('Unexpected full editor'),
              save: (record) async {
                writes.add(record);
                await store.saveRecord(record);
                setState(() {});
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(_cell, findsOneWidget);
  }

  Future<void> dispose() async {
    await tester.pumpWidget(const SizedBox());
    await store.shutdown();
  }

  Offset get blank {
    final rect = tester.getRect(_grid);
    return Offset(
      rect.left + rect.width * .65,
      rect.top + rect.height * 2.5 / 144,
    );
  }

  List<Map<String, dynamic>> get records =>
      store.recordsFor(_day).map((r) => r.toJson()).toList();

  Future<void> rightClick(Offset point) async {
    await tester.tapAt(
      point,
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();
  }

  Future<void> escape() async {
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(_input, findsNothing);
    expect(writes, isEmpty);
  }

  void checkPhotoAndFont(String caption) {
    final style = tester.widget<Text>(_caption(caption)).style!;
    expect(style.fontSize, 18);
    expect(style.color, const Color(0xff204982));
    final cover = tester.widget<Image>(
      find.descendant(of: _cell, matching: find.byType(Image)),
    );
    expect(cover.alignment, const Alignment(-.4, .6));
    expect(
      (cover.image as MemoryImage).bytes,
      base64Decode(_photo.split(',').last),
    );
  }
}

void main() {
  testWidgets('new activity previews every edit in the grid until Escape', (
    tester,
  ) async {
    final sheet = _Sheet(tester);
    await sheet.mount();
    final before = sheet.records;
    final mouse = await tester.startGesture(
      sheet.blank,
      kind: PointerDeviceKind.mouse,
    );
    await mouse.moveBy(Offset(0, tester.getSize(_grid).height * 7 / 144));
    await mouse.up();
    await tester.pumpAndSettle();
    expect(_input, findsOneWidget);
    String? last;
    for (final text in ['清', '清晨', '清晨散步']) {
      await tester.enterText(_input, text);
      await tester.pump();
      expect(_caption(text), findsOneWidget);
      if (last != null) expect(_caption(last), findsNothing);
      expect(sheet.writes, isEmpty);
      expect(sheet.records, before);
      last = text;
    }
    await sheet.escape();
    expect(_caption('清晨散步'), findsNothing);
    expect(sheet.records, before);
    await sheet.dispose();
  });

  testWidgets(
    'editing a photo caption previews the saved font and Escape restores it',
    (tester) async {
      final sheet = _Sheet(tester);
      await sheet.mount();
      final before = sheet.records;
      await tester.tapAt(
        tester.getCenter(_cell),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(_input, findsOneWidget);
      var last = '阅读和摘录';
      for (final text in ['画', '画画', '画画和写字']) {
        await tester.enterText(_input, text);
        await tester.pump();
        expect(_caption(last), findsNothing);
        sheet.checkPhotoAndFont(text);
        expect(sheet.writes, isEmpty);
        expect(sheet.records, before);
        last = text;
      }
      await sheet.escape();
      expect(_caption(last), findsNothing);
      sheet.checkPhotoAndFont('阅读和摘录');
      expect(sheet.records, before);
      await sheet.dispose();
    },
  );

  testWidgets(
    'right-click ignores empty rows, removes one record, and Undo restores its snapshot',
    (tester) async {
      final sheet = _Sheet(tester);
      await sheet.mount();
      final before = sheet.records;
      await sheet.rightClick(sheet.blank);
      expect(sheet.writes, isEmpty);
      expect(sheet.records, before);
      expect(_input, findsNothing);
      expect(find.text('撤销'), findsNothing);

      await sheet.rightClick(tester.getCenter(_cell));
      expect(sheet.writes.single.deleted, isTrue);
      expect(sheet.writes.single.id, 'study');
      expect(sheet.records, [before.last]);
      expect(_cell, findsNothing);
      expect(_caption('午餐'), findsOneWidget);
      expect(_input, findsNothing);
      final undo = find.descendant(
        of: find.byType(SnackBar),
        matching: find.text('撤销'),
      );
      expect(undo.hitTestable(), findsOneWidget);
      await tester.tap(undo);
      await tester.pumpAndSettle();
      expect(sheet.writes, hasLength(2));
      expect(sheet.records, before);
      sheet.checkPhotoAndFont('阅读和摘录');
      final saved = await sheet.store.storage.read('local');
      expect(saved!['activityRecords'], unorderedEquals(before));
      await sheet.dispose();
    },
  );
}
