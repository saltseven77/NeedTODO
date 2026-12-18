import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../model.dart';
import '../user_message.dart';
import 'components.dart';
import 'planner_math.dart';
import 'record_font.dart';

part 'planner_canvas.dart';
part 'activity_sheet.dart';

class DayTimeline extends StatefulWidget {
  const DayTimeline({
    super.key,
    required this.tasks,
    required this.appearance,
    this.selectedDate,
    this.currentTime,
    required this.edit,
    this.toggle,
    this.compose,
    this.create,
    this.save,
    this.merge,
    this.split,
  });

  final List<Todo> tasks;
  final Appearance appearance;
  final DateTime? selectedDate, currentTime;
  final ValueChanged<Todo> edit;
  final ValueChanged<Todo>? toggle;
  final void Function(int, int, String, int, RecordFont)? compose;
  final void Function(int start, int end)? create;
  final Future<void> Function(List<Todo>)? merge;
  final Future<void> Function(Todo)? split;
  final Future<void> Function(Todo)? save;

  @override
  State<DayTimeline> createState() => _DayTimelineState();
}

String _duration(int minutes) {
  if (minutes < 60) return '$minutes 分钟';
  final rest = minutes % 60;
  return '${minutes ~/ 60} 小时${rest == 0 ? "" : " $rest 分"}';
}

class _DayTimelineState extends State<DayTimeline> {
  final _scroll = ScrollController();
  final _sheet = GlobalKey();
  final _viewport = GlobalKey();
  final _selected = <String>{};
  bool _choosing = false, _busy = false;
  bool _table = true;
  int? _anchor, _cursor, _hover;
  Timer? _edge, _clock;
  Offset? _pointer;
  double _row = 18;

  Palette get palette => widget.appearance.palette;
  DateTime get now => widget.currentTime ?? DateTime.now();
  bool get today =>
      widget.selectedDate == null ||
      dayKey(now) == dayKey(widget.selectedDate!);
  double get height => slotsPerDay * _row;
  List<Todo> get chosen =>
      widget.tasks.where((t) => _selected.contains(t.id)).toList();
  bool canMerge(Todo t) =>
      t.startMinute != null &&
      t.courseId == null &&
      !t.deleted &&
      t.scope == 'day';
  DayRange? get selection =>
      _anchor == null ? null : rangeBetween(_anchor!, _cursor!);

  @override
  void initState() {
    super.initState();
    _locate();
    if (widget.currentTime == null) {
      _clock = Timer.periodic(const Duration(minutes: 1), (_) {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void didUpdateWidget(DayTimeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selectedDate != oldWidget.selectedDate ||
        widget.currentTime != oldWidget.currentTime) {
      _clear();
      _stopDrag();
      _locate();
    } else {
      _selected.retainAll(widget.tasks.where(canMerge).map((t) => t.id));
    }
  }

  void _locate() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final first = widget.tasks.map((t) => t.startMinute).whereType<int>();
      final minute = today
          ? now.hour * 60
          : (first.isEmpty ? 0 : first.reduce(math.min));
      _jump(minute, animate: false);
    });
  }

  void _jump(int minute, {bool animate = true}) {
    if (!_scroll.hasClients || _sheet.currentContext == null) return;
    final position = _scroll.position;
    final sheet = _sheet.currentContext!.findRenderObject()! as RenderBox;
    final viewport = _viewport.currentContext!.findRenderObject()! as RenderBox;
    final offset =
        sheet.localToGlobal(Offset.zero, ancestor: viewport).dy +
        position.pixels;
    final target =
        (offset +
                minute * height / 1440 -
                math.min(48.0, position.viewportDimension * .12))
            .clamp(0.0, position.maxScrollExtent);
    if (animate) {
      unawaited(
        _scroll.animateTo(
          target,
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
        ),
      );
    } else {
      _scroll.jumpTo(target);
    }
  }

  void _stopDrag() {
    _edge?.cancel();
    _edge = null;
    _pointer = null;
    _anchor = _cursor = _hover = null;
  }

  @override
  void dispose() {
    _stopDrag();
    _clock?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  int _slot(Offset point) {
    final box = _sheet.currentContext!.findRenderObject()! as RenderBox;
    return slotAt(box.globalToLocal(point).dy, height);
  }

  void _start(Offset point) {
    if (_choosing || widget.create == null) return;
    setState(() {
      _pointer = point;
      _hover = null;
      _anchor = _cursor = _slot(point);
    });
    _edge?.cancel();
    _edge = Timer.periodic(const Duration(milliseconds: 24), (_) {
      if (_pointer == null || !_scroll.hasClients) return;
      final box = _viewport.currentContext!.findRenderObject()! as RenderBox;
      final dy = box.globalToLocal(_pointer!).dy;
      final delta = dy < 26
          ? dy - 26
          : dy > box.size.height - 26
          ? dy - box.size.height + 26
          : 0.0;
      if (delta == 0) return;
      final pos = _scroll.position;
      final next = (pos.pixels + delta.clamp(-16.0, 16.0)).clamp(
        0.0,
        pos.maxScrollExtent,
      );
      if (next == pos.pixels) return;
      _scroll.jumpTo(next);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _pointer != null) _drag(_pointer!);
      });
    });
  }

  void _drag(Offset point) {
    if (_anchor == null) return;
    _pointer = point;
    final slot = _slot(point);
    if (_cursor != slot) setState(() => _cursor = slot);
  }

  void _finish() {
    final span = selection;
    setState(_stopDrag);
    if (span != null) widget.create?.call(span.start, span.end);
  }

  void _clear() {
    _choosing = false;
    _selected.clear();
  }

  void _pick(Todo t) {
    if (!canMerge(t) || _busy) return;
    setState(() {
      _choosing = true;
      if (!_selected.add(t.id)) _selected.remove(t.id);
    });
  }

  // Only the record view supplies save. Never turn a task or a generated
  // course into a deletion target when this widget is used elsewhere.
  Future<bool> _removeRecord(Todo original) async {
    final save = widget.save;
    if (save == null || _busy || !canMerge(original)) return false;
    final messenger = ScaffoldMessenger.of(context);
    if (!widget.tasks.any(
      (t) => t.id == original.id && t.updated == original.updated,
    )) {
      messenger.showSnackBar(const SnackBar(content: Text('记录已变化，请重新选择')));
      return false;
    }
    setState(() => _busy = true);
    try {
      await save(original.copy(deleted: true));
      if (!messenger.mounted) return true;
      final time = taskRange(original);
      final caption = original.title.trim().isEmpty ? '图片记录' : original.title;
      messenger.showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 8),
          persist: false,
          showCloseIcon: true,
          content: Text(
            '已删除 ${minuteLabel(time.start)}–${minuteLabel(time.end)}  $caption',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          action: SnackBarAction(
            label: '撤销',
            onPressed: () async {
              try {
                await save(original);
              } catch (e) {
                if (messenger.mounted) {
                  messenger.showSnackBar(
                    SnackBar(content: Text('恢复失败，${userMessage(e)}')),
                  );
                }
              }
            },
          ),
        ),
      );
      return true;
    } catch (e) {
      if (messenger.mounted) {
        messenger.showSnackBar(SnackBar(content: Text(userMessage(e))));
      }
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _apply() async {
    final items = chosen;
    if (_busy || items.isEmpty) return;
    final split = items.length == 1;
    if (split && items.single.parts.isEmpty) return;
    final start = items.map((t) => taskRange(t).start).reduce(math.min);
    final end = items.map((t) => taskRange(t).end).reduce(math.max);
    final gap = end - start - occupiedMinutes(items);
    final action = split ? '拆回' : '合并';
    final details = split
        ? '恢复原来的 ${items.single.parts.length} 项记录、日期和时间。合并后新增的图片会放在第一项。'
        : '${minuteLabel(start)} – ${minuteLabel(end)}　${_duration(end - start)}'
              '${gap > 0 ? "\n其中有 ${_duration(gap)} 的空档，也会一起合并。" : ""}'
              '\n保留图片，可随时拆回原记录。';
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(split ? '拆回原记录？' : '合并 ${items.length} 项记录？'),
        content: Text(details, style: const TextStyle(height: 1.65)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(action),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    setState(() => _busy = true);
    try {
      if (split) {
        await widget.split!(items.single);
      } else {
        await widget.merge!(items);
      }
      if (mounted) setState(_clear);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(userMessage(error))));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _bar() {
    final items = chosen;
    final canSplit =
        items.length == 1 &&
        items.single.parts.isNotEmpty &&
        widget.split != null;
    final span = selection;
    final minutes = occupiedMinutes(widget.tasks);
    final info = span != null
        ? '${minuteLabel(span.start)} – ${minuteLabel(span.end)}   ${_duration(span.end - span.start)}'
        : _choosing
        ? (items.isEmpty ? '点选要合并的记录' : '已选 ${items.length} 项')
        : minutes == 0
        ? '拖选时段 · 每格 10 分钟'
        : '已记录 ${_duration(minutes)}';
    final accent = palette.accent;
    Widget link(String text, VoidCallback? onTap, {bool strong = false}) =>
        TextButton(
          style: TextButton.styleFrom(
            foregroundColor: strong ? palette.background : accent,
            backgroundColor: strong && onTap != null ? accent : null,
            minimumSize: const Size(36, 28),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            padding: const EdgeInsets.symmetric(horizontal: 9),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(9),
            ),
          ),
          onPressed: onTap,
          child: Text(
            text,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
          ),
        );
    return Row(
      children: [
        Expanded(
          child: Text(
            info,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: span != null ? accent : palette.text,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        if (_choosing) ...[
          link('取消', _busy ? null : () => setState(_clear)),
          link(
            canSplit ? '拆回' : '合并',
            !_busy && (items.length >= 2 || canSplit) ? _apply : null,
            strong: true,
          ),
        ] else if (span == null) ...[
          if (widget.save != null)
            ActionIcon(
              Icons.table_rows_outlined,
              '活动表',
              () => setState(() => _table = true),
              color: accent,
              compact: true,
            ),
          if (widget.merge != null && widget.tasks.any(canMerge))
            link('多选', () => setState(() => _choosing = true)),
          ActionIcon(
            Icons.my_location_outlined,
            '定位当前时间',
            () => _jump(now.hour * 60 + now.minute),
            compact: true,
            color: accent,
          ),
          ActionIcon(
            _row == 18 ? Icons.zoom_in_outlined : Icons.zoom_out_outlined,
            _row == 18 ? '放大时间格' : '还原时间格',
            () {
              final ratio = _scroll.hasClients ? _scroll.offset / height : 0.0;
              setState(() => _row = _row == 18 ? 34 : 18);
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted && _scroll.hasClients) {
                  _scroll.jumpTo(
                    (ratio * height).clamp(
                      0.0,
                      _scroll.position.maxScrollExtent,
                    ),
                  );
                }
              });
            },
            compact: true,
            color: accent,
          ),
          if (widget.create != null)
            link('＋ 时段', () {
              final start = (now.hour * 6 + now.minute ~/ 10) * 10;
              widget.create!(start, start + 10);
            }, strong: true),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_table && widget.save != null) {
      return _ActivitySheet(
        config: widget,
        remove: _removeRecord,
        choosing: _choosing,
        chosenIds: Set.of(_selected),
        selectionBar: _choosing ? _bar() : null,
        pick: _pick,
        select: () => setState(() => _choosing = true),
        changeView: () {
          setState(() => _table = false);
          _locate();
        },
      );
    }
    final untimed = widget.tasks.where((t) => t.startMinute == null);
    final appointments = AppointmentBox.arrange(widget.tasks, height);
    final clock = today ? now.hour * 60 + now.minute : null;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(17, 4, 15, 0),
          child: Column(
            children: [
              SizedBox(height: 34, child: _bar()),
              _Overview(appointments, palette, clock, _jump),
            ],
          ),
        ),
        Expanded(
          child: SizedBox(
            key: _viewport,
            width: double.infinity,
            child: Scrollbar(
              controller: _scroll,
              child: SingleChildScrollView(
                controller: _scroll,
                padding: const EdgeInsets.fromLTRB(12, 10, 14, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (untimed.isNotEmpty) ...[
                      Text(
                        '未安排时间',
                        style: TextStyle(
                          color: palette.text.withValues(alpha: .65),
                          fontSize: 11,
                        ),
                      ),
                      for (final task in untimed)
                        Row(
                          children: [
                            ActionIcon(
                              task.done
                                  ? Icons.check_circle
                                  : Icons.radio_button_unchecked,
                              '切换完成状态',
                              () => widget.toggle?.call(task),
                              compact: true,
                              color: palette.accent,
                            ),
                            Expanded(
                              child: InkWell(
                                onTap: () => widget.edit(task),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 8,
                                  ),
                                  child: Text(
                                    task.title,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(color: palette.text),
                                  ),
                                ),
                              ),
                            ),
                            if (task.images.isNotEmpty)
                              Icon(
                                Icons.photo_outlined,
                                color: palette.accent,
                                size: 16,
                              ),
                          ],
                        ),
                      const SizedBox(height: 14),
                    ],
                    SizedBox(
                      key: _sheet,
                      height: height,
                      child: LayoutBuilder(
                        builder: (context, c) {
                          const gutter = 52.0;
                          final width = math.max(1.0, c.maxWidth - gutter);
                          final span = selection;
                          return Stack(
                            clipBehavior: Clip.none,
                            children: [
                              Positioned.fill(
                                child: CustomPaint(
                                  painter: _Grid(palette, _row),
                                ),
                              ),
                              for (int h = 0; h <= 24; h++)
                                Positioned(
                                  top: h * 6 * _row - 8,
                                  left: 0,
                                  width: gutter - 5,
                                  child: IgnorePointer(
                                    child: Text(
                                      minuteLabel(h * 60),
                                      style: TextStyle(
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                        color: today && h == now.hour
                                            ? palette.accent
                                            : palette.text.withValues(
                                                alpha: .66,
                                              ),
                                      ),
                                    ),
                                  ),
                                ),
                              Positioned.fill(child: _surface()),
                              for (final box in appointments)
                                Positioned(
                                  top: box.top + 1,
                                  left:
                                      gutter + width * box.column / box.columns,
                                  width: math.max(1.0, width / box.columns - 3),
                                  height: box.bottom - box.top - 2,
                                  child: _Entry(
                                    task: box.task,
                                    appearance: widget.appearance,
                                    checked: _selected.contains(box.task.id),
                                    selecting: _choosing,
                                    onTap: () => _choosing
                                        ? _pick(box.task)
                                        : widget.edit(box.task),
                                    onSelect:
                                        widget.merge != null &&
                                            canMerge(box.task)
                                        ? () => _pick(box.task)
                                        : null,
                                    onRemove:
                                        widget.save != null &&
                                            !_choosing &&
                                            canMerge(box.task)
                                        ? () =>
                                              unawaited(_removeRecord(box.task))
                                        : null,
                                    onToggle: widget.toggle == null
                                        ? null
                                        : () => widget.toggle!(box.task),
                                  ),
                                ),
                              if (clock != null)
                                Positioned(
                                  left: gutter - 5,
                                  right: 0,
                                  top: clock * height / 1440 - 3,
                                  child: IgnorePointer(
                                    child: Row(
                                      children: [
                                        Container(
                                          width: 6,
                                          height: 6,
                                          decoration: BoxDecoration(
                                            color: palette.accent,
                                            shape: BoxShape.circle,
                                          ),
                                        ),
                                        Expanded(
                                          child: Divider(
                                            height: 1,
                                            color: palette.accent,
                                            thickness: 1,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              if (span != null || _hover != null && !_choosing)
                                _highlight(
                                  span ?? rangeBetween(_hover!, _hover!),
                                  gutter,
                                ),
                            ],
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _surface() => MouseRegion(
    cursor: _choosing ? SystemMouseCursors.basic : SystemMouseCursors.precise,
    onHover: (event) {
      if (_anchor != null || _choosing) return;
      final next = _slot(event.position);
      if (next != _hover) setState(() => _hover = next);
    },
    onExit: (_) {
      if (mounted && _hover != null) setState(() => _hover = null);
    },
    child: GestureDetector(
      key: const ValueKey('planner-grid'),
      behavior: HitTestBehavior.opaque,
      // A touch drag scrolls normally. Holding first starts a selection.
      onTapUp: (d) {
        if (_choosing || widget.create == null) return;
        final s = _slot(d.globalPosition) * slotMinutes;
        setState(() => _hover = null);
        widget.create!(s, s + slotMinutes);
      },
      onLongPressStart: (d) => _start(d.globalPosition),
      onLongPressMoveUpdate: (d) => _drag(d.globalPosition),
      onLongPressEnd: (_) => _finish(),
      onLongPressCancel: () {
        if (_anchor != null) setState(_stopDrag);
      },
      child: GestureDetector(
        supportedDevices: const {
          PointerDeviceKind.mouse,
          PointerDeviceKind.stylus,
        },
        behavior: HitTestBehavior.opaque,
        dragStartBehavior: DragStartBehavior.down,
        onVerticalDragStart: (d) => _start(d.globalPosition),
        onVerticalDragUpdate: (d) => _drag(d.globalPosition),
        onVerticalDragEnd: (_) => _finish(),
        onVerticalDragCancel: () {
          if (_anchor != null) setState(_stopDrag);
        },
      ),
    ),
  );

  Widget _highlight(DayRange span, double gutter) {
    final active = _anchor != null;
    return Positioned(
      top: span.start * height / 1440,
      left: gutter,
      right: 0,
      height: (span.end - span.start) * height / 1440,
      child: IgnorePointer(
        child: Container(
          alignment: Alignment.centerRight,
          decoration: BoxDecoration(
            color: palette.accent.withValues(alpha: active ? 0.23 : .09),
            border: Border.all(
              color: palette.accent.withValues(alpha: active ? 0.9 : .3),
            ),
            borderRadius: BorderRadius.circular(5),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Text(
            '${minuteLabel(span.start)} – ${minuteLabel(span.end)}',
            style: TextStyle(
              fontSize: 10,
              color: palette.accent,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}
