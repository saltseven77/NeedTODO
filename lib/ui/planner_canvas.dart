part of 'day_planner.dart';

class _Grid extends CustomPainter {
  final Palette palette;
  final double row;
  _Grid(this.palette, this.row);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..strokeWidth = 1;
    final shade = Paint()..color = palette.accent.withValues(alpha: .034);
    for (final hour in [0, 22]) {
      canvas.drawRect(
        Rect.fromLTWH(
          52,
          hour * 6 * row,
          math.max(0, size.width - 52),
          (hour == 0 ? 6 : 2) * 6 * row,
        ),
        shade,
      );
    }
    for (var slot = 0; slot <= slotsPerDay; slot++) {
      final y = slot * row;
      final whole = slot % 6 == 0;
      final half = slot % 6 == 3;
      paint.color = palette.text.withValues(
        alpha: whole
            ? 0.18
            : half
            ? 0.10
            : .052,
      );
      canvas.drawLine(Offset(whole ? 45 : 52, y), Offset(size.width, y), paint);
      if (!whole) {
        paint.color = palette.text.withValues(alpha: .3);
        canvas.drawLine(Offset(half ? 43 : 48, y), Offset(52, y), paint);
        if (half || row > 20) {
          final text = TextPainter(
            text: TextSpan(
              text: (slot % 6 * 10).toString(),
              style: TextStyle(
                color: palette.text.withValues(alpha: .45),
                fontFamily: 'Segoe UI',
                fontSize: 9,
              ),
            ),
            textDirection: TextDirection.ltr,
          )..layout();
          text.paint(canvas, Offset(37 - text.width, y - text.height / 2));
          text.dispose();
        }
      }
    }
  }

  @override
  bool shouldRepaint(_Grid old) => palette != old.palette || row != old.row;
}

/// One tap navigates to any hour. Occupied strips are clipped to real times.
class _Overview extends StatelessWidget {
  final List<AppointmentBox> boxes;
  final Palette palette;
  final int? clock;
  final ValueChanged<int> jump;
  const _Overview(this.boxes, this.palette, this.clock, this.jump);
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      final w = c.maxWidth;
      void go(Offset p) => jump(((p.dx / w) * 24).floor().clamp(0, 23) * 60);
      return MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          key: const ValueKey('planner-overview'),
          behavior: HitTestBehavior.opaque,
          onTapUp: (e) => go(e.localPosition),
          onHorizontalDragUpdate: (e) => go(e.localPosition),
          child: SizedBox(
            height: 35,
            child: Stack(
              children: [
                for (int h = 0; h < 24; h++)
                  Positioned(
                    left: h * w / 24,
                    top: 6,
                    width: math.max(1, w / 24 - 1.5),
                    height: 7,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: palette.accent.withValues(
                          alpha: h < 6 || h >= 22 ? 0.08 : .16,
                        ),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                for (final box in boxes)
                  Positioned(
                    top: 6,
                    left: w * taskRange(box.task).start / 1440,
                    width: math.max(
                      2,
                      w *
                          (taskRange(box.task).end -
                              taskRange(box.task).start) /
                          1440,
                    ),
                    height: 7,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: palette.accent.withValues(
                          alpha: box.task.done ? 0.42 : .9,
                        ),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                if (clock != null)
                  Positioned(
                    left: (w * clock! / 1440).clamp(0.0, math.max(0.0, w - 2)),
                    top: 3,
                    height: 13,
                    width: 2,
                    child: ColoredBox(color: palette.text),
                  ),
                for (int h = 0; h <= 24; h += 6)
                  Positioned(
                    left: (w * h / 24 - 7).clamp(0.0, math.max(0.0, w - 14)),
                    top: 17,
                    child: Text(
                      h.toString().padLeft(2, '0'),
                      style: TextStyle(
                        fontSize: 10,
                        color: palette.text.withValues(alpha: .6),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

class _Entry extends StatelessWidget {
  final Todo task;
  final Appearance appearance;
  final bool checked, selecting;
  final VoidCallback onTap;
  final VoidCallback? onToggle, onRemove;
  final VoidCallback? onSelect;
  const _Entry({
    required this.task,
    required this.appearance,
    required this.checked,
    required this.selecting,
    required this.onTap,
    required this.onSelect,
    required this.onToggle,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final p = appearance.palette;
    final ink = task.ink(appearance);
    final merged = task.parts.length;
    final photo = task.images.isEmpty ? null : imageBytes(task.images.first);
    final span = taskRange(task);
    final label = task.endMinute == null
        ? minuteLabel(span.start)
        : taskTimeLabel(task);
    final detail = [
      label,
      if (merged > 0) '$merged 项',
      if (task.category.isNotEmpty) task.category,
    ].join('  ·  ');
    return Tooltip(
      message: '$detail  ${task.title}',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          onLongPress: onSelect,
          onSecondaryTap: onRemove ?? onSelect,
          child: Opacity(
            opacity: selecting && onSelect == null ? .48 : 1,
            child: Container(
              key: ValueKey('timeline-event-${task.id}'),
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: task.background(appearance),
                borderRadius: BorderRadius.circular(8),
                border: checked
                    ? Border.all(color: p.accent, width: 1.6)
                    : null,
              ),
              child: LayoutBuilder(
                builder: (context, c) {
                  final compact = c.maxHeight < 50;
                  final tiny = c.maxHeight < 25;
                  final roomy = c.maxWidth > 130;
                  if (photo != null && onToggle == null) {
                    return Stack(
                      fit: StackFit.expand,
                      children: [
                        _RecordCover(record: task, photo: photo, ink: ink),
                        if (selecting)
                          Align(
                            alignment: Alignment.centerLeft,
                            child: Icon(
                              checked
                                  ? Icons.check_circle
                                  : Icons.circle_outlined,
                              size: 16,
                              color: p.accent,
                            ),
                          ),
                      ],
                    );
                  }
                  final cover = photo != null && c.maxWidth > 105;
                  return Row(
                    children: [
                      if (c.maxWidth > 10)
                        Container(
                          width: 3,
                          color: checked
                              ? p.accent
                              : Color.alphaBlend(
                                  task.background(appearance),
                                  p.accent.withValues(alpha: .72),
                                ),
                        ),
                      if (c.maxWidth > 74 &&
                          (selecting ? onSelect != null : onToggle != null))
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: selecting ? onSelect : onToggle,
                          child: SizedBox(
                            width: 27,
                            height: math.min(40, c.maxHeight),
                            child: Icon(
                              selecting
                                  ? (checked
                                        ? Icons.check_circle
                                        : Icons.circle_outlined)
                                  : task.done
                                  ? Icons.check_circle
                                  : Icons.radio_button_unchecked,
                              size: tiny ? 13 : 16,
                              color: ink.withValues(alpha: .74),
                            ),
                          ),
                        ),
                      Expanded(
                        child: Padding(
                          padding: EdgeInsets.only(
                            left: c.maxWidth > 74 ? 0 : 4,
                            right: 3,
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Flexible(
                                child: Text(
                                  task.title,
                                  maxLines: !compact && c.maxHeight > 76
                                      ? 2
                                      : 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: RecordFont.of(task)
                                        .displaySize(c.maxHeight, tiny),
                                    height: tiny ? 1 : 1.25,
                                    fontWeight: FontWeight.w600,
                                    color: task.captionColor == null
                                        ? ink
                                        : Color(task.captionColor!),
                                    decoration: task.done
                                        ? TextDecoration.lineThrough
                                        : null,
                                  ),
                                ),
                              ),
                              if (!compact)
                                Padding(
                                  padding: const EdgeInsets.only(top: 3),
                                  child: Text(
                                    detail,
                                    overflow: TextOverflow.ellipsis,
                                    maxLines: 1,
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      height: 1.2,
                                      color: ink.withValues(alpha: .76),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      if (compact && roomy && c.maxWidth > (cover ? 215 : 170))
                        Padding(
                          padding: const EdgeInsets.only(right: 7),
                          child: Text(
                            label,
                            style: TextStyle(
                              fontSize: 10,
                              color: ink.withValues(alpha: .78),
                            ),
                          ),
                        ),
                      if (compact && merged > 0 && roomy && !tiny)
                        Icon(Icons.layers_outlined, size: 15, color: ink),
                      if (cover)
                        Padding(
                          padding: const EdgeInsets.all(3),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(6),
                            child: SizedBox(
                              width: math.min(
                                c.maxWidth * .32,
                                math.min(142.0, c.maxHeight * 1.42),
                              ),
                              height: math.min(c.maxHeight, 125),
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  Image.memory(
                                    photo,
                                    fit: BoxFit.cover,
                                    cacheWidth: 300,
                                    errorBuilder: (_, _, _) => const Icon(
                                      Icons.broken_image_outlined,
                                      size: 15,
                                    ),
                                  ),
                                  if (task.images.length > 1 && !tiny)
                                    Align(
                                      alignment: Alignment.bottomRight,
                                      child: ColoredBox(
                                        color: Colors.black54,
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 4,
                                          ),
                                          child: Text(
                                            '+${task.images.length - 1}',
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 10,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}
