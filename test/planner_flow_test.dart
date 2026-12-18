import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:needtodo/app.dart';
import 'package:needtodo/model.dart';
import 'package:needtodo/store.dart';
import 'package:needtodo/ui/planner_fields.dart';
import 'package:needtodo/ui/record_editor.dart';

import 'memory_storage.dart';

void main() {
  testWidgets(
    'overview keeps both ends visible when resized, editing and returning from zoom',
    (tester) async {
      final view = tester.view;
      addTearDown(view.resetDevicePixelRatio);
      addTearDown(view.resetPhysicalSize);
      final store = AppStore(MemoryStorage())
        ..local = true
        ..ready = true;
      store.document.reminders.timeline = true;
      final today = dayKey(DateTime.now());
      await store.saveRecord(
        Todo(title: '深夜记录', date: today, startMinute: 1430, endMinute: 1440),
      );
      view.devicePixelRatio = 1.25;
      view.physicalSize = const Size(1920, 1020);
      await tester.pumpWidget(NeedTodoApp(store: store));
      await tester.pumpAndSettle();
      final grid = find.byKey(const ValueKey('activity-grid'));
      void checkFit() {
        expect(tester.takeException(), isNull);
        final area = tester.getRect(grid);
        expect(area.top, greaterThanOrEqualTo(0));
        expect(
          area.bottom,
          lessThanOrEqualTo(
            view.physicalSize.height / view.devicePixelRatio + .01,
          ),
        );
        final start = tester.getRect(find.text('00:00–01:00'));
        final end = tester.getRect(find.text('23:00–24:00'));
        expect(start.top, greaterThanOrEqualTo(area.top - .1));
        expect(end.bottom, lessThanOrEqualTo(area.bottom + .1));
        expect(find.text('深夜记录').hitTestable(), findsOneWidget);
      }

      checkFit();
      expect(find.textContaining('今日记录'), findsOneWidget);
      expect(
        find.byKey(ValueKey('week-day-$today')).hitTestable(),
        findsOneWidget,
      );
      view.devicePixelRatio = 1;
      for (final size in [
        const Size(430, 700),
        const Size(660, 660),
        const Size(360, 600),
        const Size(960, 720),
      ]) {
        view.physicalSize = size;
        await tester.pumpAndSettle();
        checkFit();
      }
      await tester.tap(find.text('深夜记录'));
      await tester.pumpAndSettle();
      checkFit();
      await tester.tap(find.byTooltip('取消编辑'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('放大到 10 分钟'));
      await tester.pumpAndSettle();
      expect(
        tester.getSize(grid).height,
        greaterThan(view.physicalSize.height),
      );
      await tester.tap(find.byTooltip('查看全天'));
      await tester.pumpAndSettle();
      checkFit();
      await tester.pumpWidget(const SizedBox());
      await store.shutdown();
    },
  );

  testWidgets(
    'the week strip switches records at normal window height without mixing plans',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(660, 660);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final store = AppStore(MemoryStorage())
        ..local = true
        ..ready = true;
      final day = dayOnly(DateTime.now());
      final other = DateTime(
        day.year,
        day.month,
        day.day + (day.weekday == 7 ? -1 : 1),
      );
      store.document.reminders.timeline = true;
      await store.saveTask(
        Todo(title: '未办理', date: dayKey(day), startMinute: 0, endMinute: 60),
      );
      await store.saveRecord(
        Todo(title: '看了半小时书', date: dayKey(day), startMinute: 0, endMinute: 30),
      );
      await store.saveRecord(
        Todo(
          title: '另一日记录',
          date: dayKey(other),
          startMinute: 0,
          endMinute: 30,
        ),
      );
      await tester.pumpWidget(NeedTodoApp(store: store));
      await tester.pumpAndSettle();
      expect(find.text('未办理'), findsNothing);
      expect(find.text('看了半小时书'), findsOneWidget);
      final switcher = find.byKey(ValueKey('week-day-${dayKey(other)}'));
      expect(switcher.hitTestable(), findsOneWidget);
      await tester.tap(switcher);
      await tester.pumpAndSettle();
      expect(find.text('另一日记录'), findsOneWidget);
      expect(find.text('看了半小时书'), findsNothing);
      await tester.tap(find.byKey(ValueKey('week-day-${dayKey(day)}')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('任务'));
      await tester.pumpAndSettle();
      expect(find.text('未办理'), findsOneWidget);
      expect(find.text('看了半小时书'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await store.shutdown();
    },
  );

  test('legacy photo migrates once, records merge and split without becoming plans', () async {
    final storage = MemoryStorage();
    const date = '2026-12-18';
    final day = DateTime.parse(date);
    final record = Todo(
      title: '看画',
      date: date,
      startMinute: 30,
      endMinute: 90,
      sheetColor: 3,
      images: const ['data:image/png;base64,iVBORw0KGgo='],
      coverX: -.5,
      coverY: .6,
    );
    final task = Todo(title: '计划', date: date, startMinute: 30, endMinute: 90);
    await storage.write('session', {'local': true});
    await storage.write('local', {
      'document': Document(tasks: [task, record]).toJson(),
    });
    final store = AppStore(storage);
    await store.load();
    expect(store.recordsFor(day).single.id, record.id);
    expect(store.schedule('day', day).single.id, task.id);
    await store.saveRecord(
      Todo(date: date, title: '吃饭', startMinute: 90, endMinute: 110),
    );
    await store.mergeRecords(store.recordsFor(day));
    expect(store.recordsFor(day).single.parts.length, 2);
    await store.shutdown();
    final next = AppStore(storage);
    await next.load();
    await next.splitRecord(next.recordsFor(day).single);
    final restored = next.recordsFor(day).first;
    expect(restored.images, record.images);
    expect(restored.coverY, .6);
    expect(restored.coverX, -.5);
    expect(next.document.tasks.single.id, task.id);
    await next.saveRecord(restored.copy(deleted: true));
    expect(next.recordsFor(day).single.title, '吃饭');
    await next.shutdown();
  });

  testWidgets(
    'record a ten minute activity, check date and reopen after saving a photo',
    (tester) async {
      final storage = MemoryStorage();
      final store = AppStore(storage)
        ..local = true
        ..ready = true;
      store.document.reminders.timeline = true;
      final date = dayKey(DateTime.now());
      tester.view.physicalSize = const Size(430, 820);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(NeedTodoApp(store: store));
      await tester.pumpAndSettle();
      final grid = find.byKey(const ValueKey('activity-grid'));
      await tester.tapAt(tester.getTopLeft(grid) + const Offset(185, 2));
      await tester.pumpAndSettle();
      expect(find.text('00:00–00:10'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('activity-input')),
        '午夜速写',
      );
      await tester.tap(find.byTooltip('浅黄'));
      await tester.tap(find.byTooltip('保存记录'));
      await tester.pumpAndSettle();
      expect(find.text('午夜速写'), findsOneWidget);
      expect(store.recordsFor(DateTime.parse(date)).single.date, date);
      expect(store.document.tasks, isEmpty);
      expect(store.serviceDocument().tasks, isEmpty);
      final img = await rootBundle.load('assets/potato.png');
      final photo = encodePlannerPhoto(
        img.buffer.asUint8List(img.offsetInBytes, img.lengthInBytes),
      );
      await store.saveRecord(
        store.recordsFor(DateTime.parse(date)).single.copy(images: [photo]),
      );
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
      await store.shutdown();
      final fresh = AppStore(storage);
      await fresh.load();
      final item = fresh.recordsFor(DateTime.parse(date)).single;
      expect(fresh.document.tasks, isEmpty);
      expect(item.startMinute, 0);
      expect(item.endMinute, 10);
      expect(item.images, [photo]);
      expect(item.sheetColor, 2);
      await fresh.shutdown();
    },
  );

  testWidgets(
    'check schedule layout at desktop window width and export local preview',
    (tester) async {
      if (!Platform.isWindows) return;
      await tester.runAsync(() async {
        for (final pair in {
          'Segoe UI': 'C:/Windows/Fonts/msyh.ttc',
          'MaterialIcons': 'fonts/MaterialIcons-Regular.otf',
          'packages/cupertino_icons/CupertinoIcons':
              'packages/cupertino_icons/assets/CupertinoIcons.ttf',
        }.entries) {
          if (pair.value.startsWith('C:') && !File(pair.value).existsSync()) {
            continue;
          }
          final font = FontLoader(pair.key);
          font.addFont(
            pair.value.startsWith('C:')
                ? Future.value(
                    ByteData.sublistView(File(pair.value).readAsBytesSync()),
                  )
                : rootBundle.load(pair.value),
          );
          await font.load();
        }
      });
      tester.view.physicalSize = const Size(480, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = AppStore(MemoryStorage())
        ..local = true
        ..ready = true;
      store.document.reminders.timeline = true;
      final date = dayKey(DateTime.now());
      final img = await rootBundle.load('assets/potato.png');
      final photo = encodePlannerPhoto(
        img.buffer.asUint8List(img.offsetInBytes, img.lengthInBytes),
      );
      Todo entry(
        String title,
        int from,
        int to,
        int color, {
        bool attach = false,
      }) => Todo(
        date: date,
        title: title,
        startMinute: from,
        endMinute: to,
        sheetColor: color,
        images: attach ? [photo] : null,
      );
      for (final activity in [
        entry('翻了几页书', 0, 60, 0),
        entry('收拾房间，准备睡觉', 60, 120, 1),
        entry('睡了个好觉', 120, 570, 6),
        entry('煮咖啡、吃早饭', 570, 660, 2),
        entry('出门散步', 660, 720, 3),
        entry('午饭，听了一期播客', 720, 810, 6),
        entry('泥土豆 · 表情草图', 810, 1000, 0, attach: true),
        entry('回消息，整理素材', 1000, 1080, 5),
        entry('做晚饭', 1080, 1200, 2),
        entry('看电影，记下喜欢的镜头', 1200, 1350, 4),
        entry('洗漱，写日记', 1350, 1440, 3),
      ]) {
        await store.saveRecord(activity);
      }
      final boundary = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: NeedTodoApp(store: store),
        ),
      );
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await precacheImage(
          MemoryImage(Uri.parse(photo).data!.contentAsBytes()),
          boundary.currentContext!,
        );
      });
      await tester.pumpAndSettle();
      expect(find.text('泥土豆 · 表情草图'), findsOneWidget);
      Future<void> shot(String name) async {
        await tester.runAsync(() async {
          final surface =
              boundary.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          final image = await surface.toImage(
            pixelRatio: name == 'today-desktop' ? 1.25 : 1.5,
          );
          final pixels = await image.toByteData(format: ui.ImageByteFormat.png);
          final folder = Directory('.cache/previews')
            ..createSync(recursive: true);
          File('${folder.path}/$name.png')
              .writeAsBytesSync(pixels!.buffer.asUint8List());
          image.dispose();
        });
      }

      final cover = find.byKey(
        ValueKey(
          'record-cover-${store.recordsFor(DateTime.parse(date)).firstWhere((t) => t.images.isNotEmpty).id}',
        ),
      );
      final cell = find.ancestor(
        of: cover,
        matching: find.byWidgetPredicate(
          (w) => w.key.toString().contains('activity-cell-'),
        ),
      );
      expect(
        tester.getSize(cover).width,
        greaterThan(tester.getSize(cell).width - 3),
      );
      expect(
        tester.getSize(cover).height,
        greaterThan(tester.getSize(cell).height - 3),
      );
      expect(tester.widget<Image>(cover).fit, BoxFit.cover);
      await shot('day-planner');
      tester.view.physicalSize = const Size(1920, 1020);
      tester.view.devicePixelRatio = 1.25;
      await tester.pumpAndSettle();
      await shot('today-desktop');
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(430, 700);
      await tester.pumpAndSettle();
      await shot('today-compact');
      tester.view.physicalSize = const Size(480, 1000);
      await tester.pumpAndSettle();
      await tester.tap(find.text('泥土豆 · 表情草图'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('activity-input')), findsOneWidget);
      await shot('activity-inline');
      await tester.tap(find.byTooltip('字体设置'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('金黄'));
      for (var i = 0; i < 5; i++) {
        await tester.tap(find.byTooltip('增大字号'));
        await tester.pump();
      }
      await tester.pumpAndSettle();
      await shot('record-font');
      await tester.tap(find.text('应用'));
      await tester.pumpAndSettle();
      final input = find.byKey(const ValueKey('activity-input'));
      await tester.enterText(input, '手绘 · 表情练习');
      await tester.pumpAndSettle();
      final live = find.descendant(of: cell, matching: find.text('手绘 · 表情练习'));
      expect(live, findsOneWidget);
      expect(tester.widget<Text>(live).style!.fontSize, 18);
      expect(tester.widget<Text>(live).style!.color, const Color(0xffffd45c));
      await shot('live-caption');
      await tester.enterText(input, '泥土豆 · 表情草图');
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('图片与详情'));
      await tester.pumpAndSettle();
      expect(find.byType(RecordEditor), findsOneWidget);
      final saved = store
          .recordsFor(DateTime.parse(date))
          .firstWhere((t) => t.images.isNotEmpty);
      expect(saved.captionColor, 0xffffd45c);
      expect(saved.captionSize, 18);
      await tester.runAsync(() async {
        final thumbs = tester.widgetList<Image>(
          find.descendant(
            of: find.byType(RecordEditor),
            matching: find.byType(Image),
          ),
        );
        for (final thumb in thumbs) {
          await precacheImage(thumb.image, boundary.currentContext!);
        }
      });
      await tester.pumpAndSettle();
      await shot('day-editor');
      await tester.pumpWidget(const SizedBox());
      await store.shutdown();
    },
  );
}
