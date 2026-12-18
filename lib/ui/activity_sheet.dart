part of 'day_planner.dart';

const _colors = recordFills;

class _ActivitySheet extends StatefulWidget {
  const _ActivitySheet({
    required this.config,
    required this.remove,
    required this.choosing,
    required this.chosenIds,
    required this.selectionBar,
    required this.pick,
    required this.select,
    required this.changeView,
  });
  final DayTimeline config;
  final Future<bool> Function(Todo) remove;
  final bool choosing;
  final Set<String> chosenIds;
  final Widget? selectionBar;
  final ValueChanged<Todo> pick;
  final VoidCallback select, changeView;

  @override
  State<_ActivitySheet> createState() => _ActivitySheetState();
}

class _ActivitySheetState extends State<_ActivitySheet> {
  final _scroll = ScrollController();
  final _grid = GlobalKey();
  final _port = GlobalKey();
  final _text = TextEditingController();
  RecordFont _font = const RecordFont();
  final _focus = FocusNode();
  bool _zoom = false, _saving = false;
  Todo? _editing, _dragged, _newRecord;
  DayRange? _range, _draft;
  int _color = 0;
  ActivityDrag _mode = ActivityDrag.move;
  double? _origin;
  Offset? _pointer;
  Timer? _timer;
  String? _hoverId;
  ActivityDrag? _hoverZone;
  DayTimeline get config => widget.config;
  Palette get p => config.appearance.palette;
  DateTime get date =>
      config.selectedDate ?? config.currentTime ?? DateTime.now();
  double _height = 0;
  double get _unit => _height / slotsPerDay;
  Color get line =>
      Color.alphaBlend(p.text.withValues(alpha: .35), p.background);
  bool get locked => _saving || _draft != null || widget.choosing;
  String _label(DayRange span) =>
      '${minuteLabel(span.start)}–${minuteLabel(span.end)}';
  int _fill(Todo t) =>
      t.sheetColor?.clamp(0, _colors.length - 1) ??
      (t.level == 'urgent'
          ? 1
          : t.level == 'important'
          ? 2
          : (t.startMinute! ~/ 60) % _colors.length);
  Color _tint(int index) => p.background.computeLuminance() < .35
      ? Color.lerp(p.background, _colors[index], .24)!
      : _colors[index];

  @override
  void didUpdateWidget(_ActivitySheet old) {
    super.didUpdateWidget(old);
    final day =
        old.config.selectedDate ?? old.config.currentTime ?? DateTime.now();
    if (dayKey(day) != dayKey(date)) {
      _stop();
      _draft = null;
      _editing = null;
      _newRecord = null;
      _hoverId = null;
      if (_scroll.hasClients) _scroll.jumpTo(0);
    }
  }

  @override
  void dispose() {
    _stop();
    _scroll.dispose();
    _focus.dispose();
    _text.dispose();
    super.dispose();
  }

  void _stop() {
    _timer?.cancel();
    _timer = null;
    _range = null;
    _dragged = null;
    _pointer = null;
    _origin = null;
  }

  double _y(Offset global) =>
      (_grid.currentContext!.findRenderObject()! as RenderBox)
          .globalToLocal(global)
          .dy;
  int _slot(double y) => slotAt(y, _height);
  void _start(
    Offset where, {
    Todo? task,
    ActivityDrag mode = ActivityDrag.move,
  }) {
    if (locked || task?.courseId != null) return;
    setState(() {
      _origin = _y(where);
      _pointer = where;
      _dragged = task;
      _mode = mode;
      _range = task == null
          ? rangeBetween(_slot(_origin!), _slot(_origin!))
          : taskRange(task);
    });
    _timer?.cancel();
    if (!_zoom) return;
    _timer = Timer.periodic(const Duration(milliseconds: 25), (_) {
      if (_pointer == null || !_scroll.hasClients || _origin == null) return;
      final port = _port.currentContext!.findRenderObject()! as RenderBox;
      final y = port.globalToLocal(_pointer!).dy;
      final delta = y < 14
          ? y - 14
          : y > port.size.height - 14
          ? y - port.size.height + 14
          : 0.0;
      final pos = _scroll.position;
      final next = (pos.pixels + delta.clamp(-10.0, 10.0)).clamp(
        0.0,
        pos.maxScrollExtent,
      );
      if (delta == 0 || next == pos.pixels) return;
      _scroll.jumpTo(next);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _pointer != null) _move(_pointer!);
      });
    });
  }

  void _move(Offset where) {
    if (_origin == null) return;
    _pointer = where;
    final y = _y(where);
    final next = _dragged == null
        ? rangeBetween(_slot(_origin!), _slot(y))
        : shiftActivity(
            taskRange(_dragged!),
            _mode,
            ((y - _origin!) / _unit).round(),
          );
    if (next != _range) setState(() => _range = next);
  }

  void _finish() {
    final task = _dragged, range = _range;
    if (range == null) return;
    setState(_stop);
    if (task == null) {
      _open(range);
    } else if (range != taskRange(task)) {
      unawaited(
        _save(
          task.copy(
            startMinute: range.start,
            endMinute: range.end,
            clearEnd: task.endMinute == null && _mode == ActivityDrag.move,
          ),
          previous: task,
        ),
      );
    }
  }

  void _open(DayRange span, [Todo? task]) {
    if (locked) return;
    if (task != null && (task.courseId != null || task.scope != 'day')) {
      config.edit(task);
      return;
    }
    setState(() {
      _draft = span;
      _editing = task;
      _newRecord = task == null
          ? Todo(
              title: '',
              date: dayKey(date),
              startMinute: span.start,
              endMinute: span.end,
            )
          : null;
      _font = RecordFont.of(task);
      _text.text = task?.title ?? '';
      _text.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _text.text.length,
      );
      _color = task == null ? (span.start ~/ 60) % _colors.length : _fill(task);
      _hoverId = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _draft != null) _focus.requestFocus();
    });
  }

  void _cancel() {
    if (_saving) return;
    setState(() {
      _draft = null;
      _editing = null;
      _newRecord = null;
      _stop();
    });
  }

  Future<void> _delete(Todo record) async {
    if (_saving || widget.choosing || _range != null) return;
    if (record.id == _newRecord?.id) {
      _cancel();
      return;
    }
    final wasEditing = _editing?.id == record.id;
    setState(() => _saving = true);
    final removed = await widget.remove(record);
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (removed && wasEditing && _editing?.id == record.id) {
        _draft = null;
        _editing = null;
        _newRecord = null;
      }
    });
  }

  void _error(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _save(Todo task, {Todo? previous, bool details = false}) async {
    if (_saving) return;
    if (previous != null &&
        !config.tasks.any(
          (t) => t.id == previous.id && t.updated == previous.updated,
        )) {
      _error('记录已变化，请重新打开后编辑');
      return;
    }
    setState(() => _saving = true);
    final originalDay = dayKey(date);
    try {
      await config.save!(task);
      if (!mounted || originalDay != dayKey(date)) return;
      setState(() {
        _draft = null;
        _editing = null;
        _newRecord = null;
        _hoverId = null;
      });
      if (details) config.edit(task);
    } catch (e) {
      if (mounted) _error(userMessage(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _submit({bool details = false}) {
    if (_draft == null || _saving) return;
    final span = _draft!, title = _text.text.trim(), old = _editing;
    if (details && old == null && config.compose != null) {
      final color = _color;
      _cancel();
      config.compose!(span.start, span.end, title, color, _font);
      return;
    }
    if (title.isEmpty && (old == null || old.images.isEmpty)) {
      if (details && old == null && config.create != null) {
        _cancel();
        config.create!(span.start, span.end);
        return;
      }
      _error('写下这段时间做了什么');
      _focus.requestFocus();
      return;
    }
    final record = (old ?? _newRecord!).copy(
      title: title,
      sheetColor: _color,
      resetCaption: true,
      captionSize: _font.size,
      captionColor: _font.color,
    );
    unawaited(_save(record, previous: old, details: details));
  }

  void _toggleZoom() {
    final mid = _scroll.hasClients && _height > 0
        ? (_scroll.offset + _scroll.position.viewportDimension / 2) / _height
        : .5;
    setState(() => _zoom = !_zoom);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final position = _scroll.position;
      position.jumpTo(
        (mid * _height - position.viewportDimension / 2).clamp(
          0.0,
          position.maxScrollExtent,
        ),
      );
    });
  }

  Widget _icon(IconData icon, String title, VoidCallback? action) =>
      ActionIcon(icon, title, action, color: p.accent, compact: true);

  Widget _tools() {
    if (widget.choosing) return widget.selectionBar!;
    final draft = _draft;
    if (draft != null) {
      return Row(
        children: [
          Expanded(
            child: TextField(
              key: const ValueKey('activity-input'),
              controller: _text,
              focusNode: _focus,
              maxLength: 160,
              maxLines: 1,
              enabled: !_saving,
              autofocus: true,
              textInputAction: TextInputAction.done,
              style: TextStyle(fontSize: 13, color: p.text),
              decoration: InputDecoration(
                counterText: '',
                hintText: '这段时间做了什么？',
                hintStyle: TextStyle(
                  color: p.text.withValues(alpha: .56),
                  fontSize: 12,
                ),
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                fillColor: p.accent.withValues(alpha: .09),
                filled: true,
              ),
              onSubmitted: (_) => _submit(),
            ),
          ),
          FontAction(
            font: _font,
            onTap: () async {
              final day = dayKey(date);
              final value = await chooseRecordFont(
                context,
                font: _font,
                text: _text.text,
                background: _tint(_color),
                foreground: p.text,
                photo: _editing?.images.firstOrNull,
                alignment: Alignment(
                  _editing?.coverX ?? 0,
                  _editing?.coverY ?? 0,
                ),
              );
              if (!mounted || _draft == null || dayKey(date) != day) return;
              if (value != null) setState(() => _font = value);
              _focus.requestFocus();
            },
          ),
          _icon(
            Icons.add_photo_alternate_outlined,
            '图片与详情',
            () => _submit(details: true),
          ),
          _icon(Icons.close, '取消编辑', _cancel),
          _icon(Icons.check, '保存记录', () => _submit()),
        ],
      );
    }
    if (_range != null) {
      return Center(
        child: Text(
          '${_label(_range!)}   ·   ${_duration(_range!.end - _range!.start)}',
          style: TextStyle(
            color: p.accent,
            fontWeight: FontWeight.w600,
            fontSize: 13,
          ),
        ),
      );
    }
    final minutes = occupiedMinutes(config.tasks);
    return Row(
      children: [
        Expanded(
          child: Text(
            minutes == 0 ? '拖选时段，写下活动' : '已记录 ${_duration(minutes)}',
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontWeight: FontWeight.w600,
              fontSize: 12,
              color: p.text,
            ),
          ),
        ),

        if (config.merge != null &&
            config.tasks.any(
              (t) => t.startMinute != null && t.courseId == null,
            ))
          TextButton(
            style: TextButton.styleFrom(
              minimumSize: const Size(42, 32),
              padding: const EdgeInsets.symmetric(horizontal: 5),
            ),
            onPressed: widget.select,
            child: Text('多选', style: TextStyle(fontSize: 12, color: p.accent)),
          ),
        _icon(
          _zoom ? Icons.zoom_out_outlined : Icons.zoom_in_outlined,
          _zoom ? '查看全天' : '放大到 10 分钟',
          _toggleZoom,
        ),
        _icon(Icons.view_agenda_outlined, '切换到时间轴', widget.changeView),
        if (config.create != null)
          _icon(Icons.add_circle_outline, '添加活动记录', () {
            final now = config.currentTime ?? DateTime.now();
            final start = (now.hour * 6 + now.minute ~/ 10) * 10;
            config.create!(start, start + 10);
          }),
      ],
    );
  }

  Widget _header(double left) {
    final span = _draft ?? _range;
    final title = span == null
        ? '今日记录   ${date.month}.${date.day.toString().padLeft(2, '0')}'
        : _label(span);
    final dark = p.background.computeLuminance() < .35;
    final text = TextStyle(
      color: p.text,
      fontSize: 12,
      fontWeight: FontWeight.w600,
    );
    return Container(
      height: 30,
      decoration: BoxDecoration(
        color: Color.alphaBlend(
          p.accent.withValues(alpha: dark ? .22 : .10),
          p.background,
        ),
        border: Border.all(color: line, width: .8),
      ),
      child: Row(
        children: [
          SizedBox(
            width: left - .8,
            child: Center(child: Text('时间段', style: text)),
          ),
          VerticalDivider(width: 1, thickness: .8, color: line),
          Expanded(
            child: Center(child: Text(title, style: text)),
          ),
        ],
      ),
    );
  }

  Widget _paintBar() => SizedBox(
    height: 32,
    child: Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (int i = 0; i < _colors.length; i++)
          Tooltip(
            message: const ['晴蓝', '杏橙', '浅黄', '草绿', '浅灰', '淡紫', '白色'][i],
            child: InkWell(
              key: ValueKey('fill-$i'),
              onTap: () => setState(() => _color = i),
              child: Container(
                width: 26,
                height: 20,
                margin: const EdgeInsets.symmetric(horizontal: 3),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(5),
                  color: _tint(i),
                  border: Border.all(
                    color: _color == i ? p.accent : line,
                    width: _color == i ? 1.6 : .5,
                  ),
                ),
                child: _color == i
                    ? Icon(Icons.check, size: 14, color: p.text)
                    : null,
              ),
            ),
          ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {const SingleActivator(LogicalKeyboardKey.escape): _cancel},
    child: LayoutBuilder(
      builder: (context, c) {
        final left = (c.maxWidth * .33).clamp(104.0, 156.0);
        final expanded = c.maxHeight > 140;
        final showColors = _draft != null && expanded && c.maxWidth >= 262;
        return Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
          child: Column(
            children: [
              SizedBox(height: 36, child: _tools()),
              if (showColors) _paintBar(),
              if (c.maxHeight > 84) _header(left),
              Expanded(
                child: ClipRect(
                  key: _port,
                  child: LayoutBuilder(
                    builder: (context, viewport) {
                      // Measure below the editor, swatches and header. The overview
                      // has no scroll position, even after leaving the detail view.
                      if (viewport.maxHeight <= 0 || viewport.maxWidth <= 0) {
                        return const SizedBox.shrink();
                      }
                      _height = _zoom ? slotsPerDay * 18.0 : viewport.maxHeight;
                      final grid = SizedBox(
                        key: _grid,
                        height: _height,
                        width: viewport.maxWidth,
                        child: _body(left, viewport.maxWidth),
                      );
                      if (!_zoom) return grid;
                      return Scrollbar(
                        controller: _scroll,
                        child: SingleChildScrollView(
                          controller: _scroll,
                          child: grid,
                        ),
                      );
                    },
                  ),
                ),
              ),
            ],
          ),
        );
      },
    ),
  );

  Widget _body(double left, double width) {
    final rows = AppointmentBox.arrange(
      _newRecord == null ? config.tasks : [...config.tasks, _newRecord!],
      _height,
      minHeight: math.min(18.0, _height / 24),
    );
    final span = _range ?? _draft;
    final right = math.max(1.0, width - left);
    return Stack(
      key: const ValueKey('activity-grid'),
      children: [
        Positioned.fill(child: ColoredBox(color: p.background)),
        for (var h = 0; h < 24; h++)
          Positioned(
            left: 0,
            right: 0,
            top: h * 6 * _unit,
            height: 6 * _unit,
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: line, width: .7)),
              ),
              child: Row(
                children: [
                  Container(
                    width: left,
                    height: 6 * _unit,
                    alignment: Alignment.center,
                    color:
                        span != null &&
                            span.start < (h + 1) * 60 &&
                            span.end > h * 60
                        ? p.accent.withValues(alpha: .14)
                        : p.accent.withValues(alpha: .032),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 3,
                        vertical: 0.5,
                      ),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          '${minuteLabel(h * 60)}–${minuteLabel((h + 1) * 60)}',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: p.text,
                            fontSize: left > 126 ? 12 : 11,
                            fontFeatures: const [FontFeature.tabularFigures()],
                            height: 1.15,
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (_zoom)
                    Expanded(
                      child: Column(
                        children: [
                          for (int i = 0; i < 6; i++)
                            Expanded(
                              child: Container(
                                alignment: Alignment.centerLeft,
                                decoration: BoxDecoration(
                                  border: Border(
                                    top: BorderSide(
                                      width: .5,
                                      color: i == 0
                                          ? Colors.transparent
                                          : p.text.withValues(alpha: .13),
                                    ),
                                  ),
                                ),
                                padding: const EdgeInsets.only(left: 6),
                                child: Text(
                                  minuteLabel(h * 60 + i * 10),
                                  style: TextStyle(
                                    fontSize: 10,
                                    color: p.text.withValues(alpha: .52),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        Positioned.fill(child: _gesture(null, 0, const SizedBox.expand())),
        for (final box in rows)
          Positioned(
            top: box.top,
            left: left + box.column * right / box.columns,
            height: box.bottom - box.top,
            width: right / box.columns,
            child: _cell(box, right / box.columns),
          ),
        if (_range != null && span != null)
          Positioned(
            left: left,
            right: 0,
            top: span.start * _height / 1440,
            height: (span.end - span.start) * _height / 1440,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: p.accent.withValues(alpha: .18),
                  border: Border.all(color: p.accent, width: 1.6),
                ),
              ),
            ),
          ),
        Positioned.fill(
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border(
                  left: BorderSide(color: line, width: .8),
                  right: BorderSide(color: line, width: .8),
                ),
              ),
            ),
          ),
        ),
        Positioned(
          top: 0,
          bottom: 0,
          left: left,
          width: .8,
          child: IgnorePointer(child: ColoredBox(color: line)),
        ),
      ],
    );
  }

  Widget _cell(AppointmentBox box, double width) {
    final t = box.task;
    final preview = t.id == _editing?.id || t.id == _newRecord?.id;
    final tall = box.bottom - box.top;
    final checked = widget.chosenIds.contains(t.id);
    final selected = checked || preview;
    final photo = t.images.isEmpty ? null : imageBytes(t.images.first);
    final color = t.courseColor != null
        ? Color.alphaBlend(t.courseColor!, p.background)
        : _tint(preview ? _color : _fill(t));
    final active =
        _hoverId == t.id && !locked && _range == null && t.courseId == null;
    final ink = t.courseText ?? p.text;
    final label = _label(taskRange(t));
    return Tooltip(
      message: '$label  ${t.title}',
      waitDuration: const Duration(milliseconds: 650),
      child: _gesture(
        t,
        tall,
        Container(
          key: ValueKey('activity-cell-${t.id}'),
          decoration: BoxDecoration(
            color: color,
            border: Border(
              top: BorderSide(color: line, width: .55),
              bottom: BorderSide(color: line, width: .65),
              left: BorderSide(
                color: box.column > 0 ? line : Colors.transparent,
                width: .65,
              ),
            ),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (preview)
                ValueListenableBuilder<TextEditingValue>(
                  valueListenable: _text,
                  builder: (context, value, _) => _caption(
                    t,
                    photo,
                    ink,
                    width,
                    tall,
                    text: value.text,
                    font: _font,
                  ),
                )
              else
                _caption(
                  t,
                  photo,
                  ink,
                  width,
                  tall,
                  text: t.title,
                  font: RecordFont.of(t),
                ),
              if (widget.choosing && width > 50)
                Align(
                  alignment: Alignment.centerLeft,
                  child: Container(
                    margin: const EdgeInsets.only(left: 4),
                    decoration: BoxDecoration(
                      color: p.background,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      checked ? Icons.check_circle : Icons.circle_outlined,
                      size: 16,
                      color: p.accent,
                    ),
                  ),
                ),
              if (selected || active)
                DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border.all(
                      color: p.accent,
                      width: selected ? 1.8 : 1,
                    ),
                  ),
                ),
              if (active && width > 42)
                for (final top in [true, false])
                  Align(
                    alignment: top
                        ? Alignment.topCenter
                        : Alignment.bottomCenter,
                    child: Container(height: 3, width: 26, color: p.accent),
                  ),
              if (active && tall > 46 && width > 123)
                Positioned(
                  top: 4,
                  left: 6,
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 10,
                      color: photo == null
                          ? ink.withValues(alpha: .7)
                          : Colors.white,
                      shadows: photo == null
                          ? null
                          : const [Shadow(color: Colors.black, blurRadius: 4)],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  // Render drafts in the same constraints and style as saved records. Only
  // the active caption listens to keystrokes, including IME composition.
  Widget _caption(
    Todo t,
    Uint8List? photo,
    Color ink,
    double width,
    double tall, {
    required String text,
    required RecordFont font,
  }) {
    if (photo != null) {
      return _RecordCover(
        record: t,
        photo: photo,
        ink: ink,
        caption: text,
        font: font,
      );
    }
    return Center(
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: width > 80 ? 6 : 1),
        child: RecordLabel(
          text: text,
          font: font,
          foreground: ink,
          compact: tall < 22,
        ),
      ),
    );
  }

  Widget _gesture(Todo? task, double tall, Widget child) {
    final editable =
        task == null || task.courseId == null && task.scope == 'day';
    ActivityDrag zone(double dy) {
      final edge = math.min(tall * .24, 6.0);
      if (dy < edge) return ActivityDrag.start;
      if (dy > tall - edge) return ActivityDrag.end;
      return ActivityDrag.move;
    }

    final canDrag = editable && !locked;
    void begin(Offset global, Offset local) {
      if (canDrag) _start(global, task: task, mode: zone(local.dy));
    }

    void hover(Offset point) {
      if (task == null || !canDrag || _range != null) return;
      final next = zone(point.dy);
      if (_hoverId != task.id || _hoverZone != next) {
        setState(() {
          _hoverId = task.id;
          _hoverZone = next;
        });
      }
    }

    return Listener(
      onPointerCancel: (_) {
        if (_origin != null) setState(_stop);
      },
      child: MouseRegion(
        cursor: !canDrag
            ? SystemMouseCursors.click
            : task == null
            ? SystemMouseCursors.precise
            : _hoverId == task.id && _hoverZone != ActivityDrag.move
            ? SystemMouseCursors.resizeUpDown
            : SystemMouseCursors.move,
        onEnter: (e) => hover(e.localPosition),
        onHover: (e) => hover(e.localPosition),
        onExit: (_) {
          if (mounted && task != null && _hoverId == task.id) {
            setState(() => _hoverId = null);
          }
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (d) {
            if (_saving) return;
            if (widget.choosing) {
              if (task != null) widget.pick(task);
              return;
            }
            if (_draft != null) {
              if (_text.text.trim().isNotEmpty ||
                  _editing?.images.isNotEmpty == true) {
                _submit();
              } else {
                _cancel();
              }
              return;
            }
            final index = _slot(_y(d.globalPosition));
            _open(
              task == null ? rangeBetween(index, index) : taskRange(task),
              task,
            );
          },
          onSecondaryTap:
              task == null || !editable || _saving || widget.choosing
              ? null
              : () => unawaited(_delete(task)),
          onLongPressStart: canDrag
              ? (d) => begin(d.globalPosition, d.localPosition)
              : null,
          onLongPressMoveUpdate: canDrag
              ? (d) => _move(d.globalPosition)
              : null,
          onLongPressEnd: canDrag ? (_) => _finish() : null,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            supportedDevices: const {
              PointerDeviceKind.mouse,
              PointerDeviceKind.stylus,
            },
            dragStartBehavior: DragStartBehavior.down,
            onVerticalDragStart: canDrag
                ? (d) => begin(d.globalPosition, d.localPosition)
                : null,
            onVerticalDragUpdate: canDrag
                ? (d) => _move(d.globalPosition)
                : null,
            onVerticalDragEnd: canDrag ? (_) => _finish() : null,
            child: child,
          ),
        ),
      ),
    );
  }
}

/// The image and caption are painted behind the gesture surface. No local crop
/// changes the attachment, so resizing an interval preserves the chosen focus.
class _RecordCover extends StatelessWidget {
  const _RecordCover({
    required this.record,
    required this.photo,
    required this.ink,
    this.caption,
    this.font,
  });
  final String? caption;
  final RecordFont? font;
  final Todo record;
  final Uint8List photo;
  final Color ink;
  @override
  Widget build(BuildContext context) => ClipRect(
    child: LayoutBuilder(
      builder: (ctx, c) {
        final compact = c.maxHeight < 35;
        return Stack(
          fit: StackFit.expand,
          children: [
            Image.memory(
              photo,
              key: ValueKey('record-cover-${record.id}'),
              fit: BoxFit.cover,
              alignment: Alignment(record.coverX, record.coverY),
              gaplessPlayback: true,
              filterQuality: FilterQuality.medium,
              errorBuilder: (_, _, _) => Center(
                child: Icon(Icons.broken_image_outlined, size: 16, color: ink),
              ),
            ),
            if ((caption ?? record.title).trim().isNotEmpty)
              RecordLabel(
                text: caption ?? record.title,
                font: font ?? RecordFont.of(record),
                foreground: Colors.white,
                compact: compact,
                photo: true,
              ),
          ],
        );
      },
    ),
  );
}
