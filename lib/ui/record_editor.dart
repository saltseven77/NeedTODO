import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../model.dart';
import 'components.dart';
import 'planner_fields.dart';
import 'record_font.dart';

class RecordEditor extends StatefulWidget {
  final Todo? record;
  final DateTime date;
  final int start, end;
  final Future<void> Function(Todo) save;
  final String initialTitle;
  final int? initialColor;
  final RecordFont? initialFont;

  const RecordEditor({
    super.key,
    required this.record,
    required this.date,
    required this.start,
    required this.end,
    required this.save,
    this.initialTitle = '',
    this.initialColor,
    this.initialFont,
  });

  @override
  State<RecordEditor> createState() => _RecordEditorState();
}

class _RecordEditorState extends State<RecordEditor> {
  late RecordFont font = widget.initialFont ?? RecordFont.of(widget.record);
  late final title = TextEditingController(
    text: widget.record?.title ?? widget.initialTitle,
  );
  late DateTime date = widget.record == null
      ? widget.date
      : DateTime.parse(widget.record!.date);
  late final interval = plannerInterval(widget.start, widget.end);
  late int start = widget.record?.startMinute ?? interval.$1;
  late int end = widget.record?.endMinute ?? interval.$2;
  late List<String> images = widget.record?.images ?? const [];
  late Alignment center = Alignment(
    widget.record?.coverX ?? 0,
    widget.record?.coverY ?? 0,
  );
  bool saving = false, loading = false;
  bool get busy => saving || loading;
  String? error;

  @override
  void dispose() {
    title.dispose();
    super.dispose();
  }

  void updateImages(List<String> next) {
    setState(() {
      if (images.firstOrNull != next.firstOrNull) center = Alignment.center;
      images = next;
      error = null;
    });
  }

  void setCover(int index) {
    final next = [...images];
    final chosen = next.removeAt(index);
    next.insert(0, chosen);
    updateImages(next);
  }

  Future<void> pickDate() async {
    final next = await chooseDate(context, date);
    if (mounted && next != null) setState(() => date = next);
  }

  Future<void> remove() async {
    final old = widget.record;
    if (busy || old == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除这条记录？'),
        content: Text(
          '${dayKey(DateTime.parse(old.date))}  ${minuteLabel(old.startMinute ?? start)}–${minuteLabel(old.endMinute ?? end)}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text(
              '确认删除',
              style: TextStyle(color: Colors.redAccent),
            ),
          ),
        ],
      ),
    );
    if (mounted && confirmed == true) await persist(old.copy(deleted: true));
  }

  Future<void> submit() async {
    if (busy) return;
    final text = title.text.trim();
    if (text.isEmpty && images.isEmpty) {
      setState(() => error = '写下活动内容或插入图片');
      return;
    }
    if (start < 0 || end > 1440 || end <= start) {
      setState(() => error = '请选择有效的起止时间');
      return;
    }
    final old =
        widget.record ??
        Todo(title: text, date: dayKey(date), sheetColor: widget.initialColor);
    await persist(
      old.copy(
        title: text,
        date: dayKey(date),
        startMinute: start,
        endMinute: end,
        images: images,
        resetCaption: true,
        captionSize: font.size,
        captionColor: font.color,
        coverX: center.x,
        coverY: center.y,
      ),
    );
  }

  Future<void> persist(Todo record) async {
    if (busy) return;
    setState(() {
      saving = true;
      error = null;
    });
    try {
      await widget.save(record);
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) {
        setState(() {
          saving = false;
          error = record.deleted ? '删除失败，请重试' : '保存失败，请重试';
        });
      }
    }
  }

  Widget _preview({required bool photo}) => IgnorePointer(
    child: ValueListenableBuilder<TextEditingValue>(
      valueListenable: title,
      builder: (_, value, _) => RecordLabel(
        text: value.text,
        font: font,
        foreground: photo ? Colors.white : ink,
        photo: photo,
      ),
    ),
  );

  Color get _fill =>
      recordFills[(widget.record?.sheetColor ??
              widget.initialColor ??
              (start ~/ 60) % 7)
          .clamp(0, 6)];

  Widget cover() {
    final data = imageBytes(images.first);
    const broken = Center(
      child: Icon(Icons.broken_image_outlined, color: muted),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Expanded(
              child: Text('封面 · 拖动调整取景', style: TextStyle(fontSize: 12)),
            ),
            TextButton(
              onPressed: busy || center == Alignment.center
                  ? null
                  : () => setState(() => center = Alignment.center),
              child: const Text('居中'),
            ),
            if (images.length > 1)
              PopupMenuButton<int>(
                tooltip: '更换封面',
                enabled: !busy,
                onSelected: setCover,
                itemBuilder: (context) => [
                  for (var index = 0; index < images.length; index++)
                    PopupMenuItem<int>(
                      value: index,
                      enabled: index != 0,
                      child: Row(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(6),
                            child: SizedBox.square(
                              dimension: 38,
                              child: switch (imageBytes(images[index])) {
                                final bytes? => Image.memory(
                                  bytes,
                                  cacheWidth: 96,
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, _, _) => broken,
                                ),
                                null => broken,
                              },
                            ),
                          ),
                          const SizedBox(width: 10),
                          Text(index == 0 ? '当前封面' : '用第 ${index + 1} 张做封面'),
                        ],
                      ),
                    ),
                ],
                child: const Padding(
                  padding: EdgeInsets.symmetric(vertical: 10, horizontal: 4),
                  child: Text('更换封面', style: TextStyle(color: blue)),
                ),
              ),
          ],
        ),
        ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: AspectRatio(
            aspectRatio: 2.6,
            child: LayoutBuilder(
              builder: (context, bounds) {
                return MouseRegion(
                  cursor: SystemMouseCursors.move,
                  child: GestureDetector(
                    key: const ValueKey('record-cover'),
                    behavior: HitTestBehavior.opaque,
                    onPanUpdate: busy
                        ? null
                        : (details) {
                            setState(() {
                              center = Alignment(
                                (center.x -
                                        2 * details.delta.dx / bounds.maxWidth)
                                    .clamp(-1.0, 1.0),
                                (center.y -
                                        2 * details.delta.dy / bounds.maxHeight)
                                    .clamp(-1.0, 1.0),
                              );
                            });
                          },
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (data == null)
                          broken
                        else
                          Image.memory(
                            data,
                            fit: BoxFit.cover,
                            alignment: center,
                            gaplessPlayback: true,
                            errorBuilder: (_, _, _) => broken,
                          ),
                        _preview(photo: true),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        const SizedBox(height: 12),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => AbsorbPointer(
    absorbing: saving,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Expanded(child: Text('活动内容', style: TextStyle(fontSize: 12))),
            FontAction(
              font: font,
              extended: true,
              onTap: () async {
                final value = await chooseRecordFont(
                  context,
                  font: font,
                  text: title.text,
                  background: _fill,
                  foreground: ink,
                  photo: images.firstOrNull,
                  alignment: center,
                );
                if (mounted && value != null) setState(() => font = value);
              },
            ),
          ],
        ),
        TextField(
          controller: title,
          autofocus: images.isEmpty,
          minLines: 2,
          maxLines: 5,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
            hintText: '记录这段时间做了什么，也可以只放图片',
            fillColor: Colors.white,
          ),
          onChanged: (_) {
            if (error != null) setState(() => error = null);
          },
        ),
        if (images.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Container(
              key: const ValueKey('detail-caption-preview'),
              height: 58,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: _fill,
                borderRadius: BorderRadius.circular(10),
              ),
              child: _preview(photo: false),
            ),
          ),
        const SizedBox(height: 8),
        Row(
          children: [
            const Expanded(child: Text('日期', style: TextStyle(fontSize: 12))),
            TextButton.icon(
              onPressed: pickDate,
              icon: const Icon(CupertinoIcons.calendar, size: 17),
              label: Text('${date.year} 年 ${date.month} 月 ${date.day} 日'),
            ),
          ],
        ),
        PlannerTimeFields(
          start: start,
          end: end,
          onChanged: (from, until) => setState(() {
            start = from;
            end = until;
            error = null;
          }),
        ),
        PlannerPhotos(
          images: images,
          enabled: !saving,
          onChanged: updateImages,
          onBusy: (value) => setState(() => loading = value),
        ),
        if (images.isNotEmpty) cover(),
        if (error != null)
          Text(
            error!,
            style: const TextStyle(color: Colors.redAccent, fontSize: 12),
          ),
        const SizedBox(height: 12),
        Row(
          children: [
            if (widget.record != null)
              TextButton(
                onPressed: busy ? null : remove,
                child: const Text(
                  '删除',
                  style: TextStyle(color: Colors.redAccent),
                ),
              ),
            const Spacer(),
            TextButton(
              onPressed: saving ? null : () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: busy ? null : submit,
              child: Text(saving ? '保存中…' : '保存'),
            ),
          ],
        ),
      ],
    ),
  );
}
