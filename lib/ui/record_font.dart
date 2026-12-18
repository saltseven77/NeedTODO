import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../model.dart';
import 'components.dart';

const recordFills = [
  Color(0xffbad7f2),
  Color(0xffffc6a2),
  Color(0xffffedba),
  Color(0xffcce6bd),
  Color(0xffe3e5ea),
  Color(0xffe2d5f6),
  Color(0xffffffff),
];

class RecordFont {
  final double? size;
  final int? color;
  const RecordFont({this.size, this.color});
  factory RecordFont.of(Todo? t) =>
      RecordFont(size: t?.captionSize, color: t?.captionColor);
  double displaySize(double height, bool compact) =>
      math.min(size ?? (compact ? 11.5 : 13.0), math.max(9.0, height / 1.22));
}

class RecordLabel extends StatelessWidget {
  const RecordLabel({
    super.key,
    required this.text,
    required this.font,
    required this.foreground,
    this.compact = false,
    this.photo = false,
  });
  final String text;
  final RecordFont font;
  final Color foreground;
  final bool compact, photo;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, c) {
      final ink = font.color == null ? foreground : Color(font.color!);
      final pad = photo && !compact ? 3.0 : 0.0;
      final height = math.max(1.0, c.maxHeight - 2 * pad);
      final size = font.displaySize(height, compact);
      final line = MediaQuery.textScalerOf(context).scale(size) * 1.18;
      final label = Text(
        text,
        textAlign: TextAlign.center,
        overflow: TextOverflow.ellipsis,
        maxLines: math.max(1, math.min(8, (height / line).floor())),
        style: TextStyle(
          color: ink,
          fontSize: size,
          fontWeight: photo ? FontWeight.w600 : FontWeight.w500,
          height: 1.18,
        ),
      );
      if (!photo) return label;
      return Center(
        child: Container(
          constraints: BoxConstraints(maxWidth: math.max(1.0, c.maxWidth - 8)),
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 5 : 9,
            vertical: pad,
          ),
          decoration: BoxDecoration(
            color: ink.computeLuminance() > .19
                ? const Color(0xA6101720)
                : const Color(0xDAFFFFFF),
            borderRadius: BorderRadius.circular(compact ? 3 : 6),
          ),
          child: label,
        ),
      );
    },
  );
}

class FontAction extends StatelessWidget {
  final RecordFont font;
  final VoidCallback onTap;
  final bool extended;
  const FontAction({
    super.key,
    required this.font,
    required this.onTap,
    this.extended = false,
  });
  @override
  Widget build(BuildContext context) => Tooltip(
    message: '字体设置',
    child: TextButton(
      key: const ValueKey('record-font-button'),
      onPressed: onTap,
      style: TextButton.styleFrom(
        minimumSize: const Size(32, 30),
        padding: const EdgeInsets.symmetric(horizontal: 5),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Aa',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  height: 1.1,
                ),
              ),
              Container(
                width: 19,
                height: 3,
                margin: const EdgeInsets.only(top: 2),
                decoration: BoxDecoration(
                  color: font.color == null ? blue : Color(font.color!),
                  borderRadius: BorderRadius.circular(2),
                  border: Border.all(width: .5, color: Colors.black26),
                ),
              ),
            ],
          ),
          if (extended)
            Padding(
              padding: const EdgeInsets.only(left: 7),
              child: Text(
                font.size == null ? '字体设置' : '字号 ${font.size!.round()}',
              ),
            ),
        ],
      ),
    ),
  );
}

Future<RecordFont?> chooseRecordFont(
  BuildContext context, {
  required RecordFont font,
  required String text,
  required Color background,
  required Color foreground,
  String? photo,
  Alignment alignment = Alignment.center,
}) => showDialog<RecordFont>(
  context: context,
  builder: (_) => _FontDialog(
    initial: font,
    text: text,
    background: background,
    foreground: foreground,
    photo: photo,
    alignment: alignment,
  ),
);

class _FontDialog extends StatefulWidget {
  const _FontDialog({
    required this.initial,
    required this.text,
    required this.background,
    required this.foreground,
    required this.photo,
    required this.alignment,
  });
  final RecordFont initial;
  final String text;
  final Color background, foreground;
  final String? photo;
  final Alignment alignment;
  @override
  State<_FontDialog> createState() => _FontDialogState();
}

class _FontDialogState extends State<_FontDialog> {
  static const colors = <String, int>{
    '墨黑': 0xff20242b,
    '纯白': 0xffffffff,
    '灰色': 0xff657180,
    '深蓝': 0xff225baf,
    '青绿': 0xff087963,
    '紫色': 0xff7546ba,
    '朱红': 0xffc43342,
    '橙色': 0xffe76d19,
    '金黄': 0xffffd45c,
    '浅绿': 0xff9cebc1,
    '天蓝': 0xff8bd7ff,
    '粉色': 0xffffb8dc,
  };
  late double? size = widget.initial.size;
  late int? color = widget.initial.color;
  late final field = TextEditingController(text: hex(color));
  bool invalid = false;
  String hex(int? value) => value == null
      ? ''
      : (value & 0xffffff).toRadixString(16).padLeft(6, '0').toUpperCase();
  void select(int? value) {
    setState(() {
      color = value;
      field.text = hex(value);
      invalid = false;
    });
  }

  @override
  void dispose() {
    field.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bytes = widget.photo == null ? null : imageBytes(widget.photo!);
    final actualSize = size ?? 13.0;
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      backgroundColor: Colors.white,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 358),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      '字体设置',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () {
                      size = null;
                      select(null);
                    },
                    child: const Text('恢复默认'),
                  ),
                ],
              ),
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Container(
                  height: 94,
                  color: widget.background,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (bytes != null)
                        Image.memory(
                          bytes,
                          fit: BoxFit.cover,
                          alignment: widget.alignment,
                          errorBuilder: (_, _, _) => const SizedBox.shrink(),
                        ),
                      Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: RecordLabel(
                            key: const ValueKey('record-font-sample'),
                            text: widget.text.trim().isEmpty
                                ? '今天的活动'
                                : widget.text.trim(),
                            foreground: bytes == null
                                ? widget.foreground
                                : Colors.white,
                            font: RecordFont(size: size, color: color),
                            photo: bytes != null,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  const Text(
                    '字号',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const Spacer(),
                  ActionIcon(
                    Icons.remove,
                    '减小字号',
                    actualSize <= 10
                        ? null
                        : () => setState(() => size = actualSize - 1),
                    compact: true,
                    color: blue,
                  ),
                  SizedBox(
                    width: 37,
                    child: Text(
                      '${actualSize.round()}',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 15,
                      ),
                    ),
                  ),
                  ActionIcon(
                    Icons.add,
                    '增大字号',
                    actualSize >= 36
                        ? null
                        : () => setState(() => size = actualSize + 1),
                    compact: true,
                    color: blue,
                  ),
                ],
              ),
              Slider(
                key: const ValueKey('record-font-size'),
                value: actualSize,
                min: 10,
                max: 36,
                divisions: 26,
                activeColor: blue,
                onChanged: (v) => setState(() => size = v.roundToDouble()),
              ),
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      '文字颜色',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                  TextButton(
                    onPressed: () => select(null),
                    child: Text(color == null && !invalid ? '✓ 自动' : '自动'),
                  ),
                ],
              ),
              LayoutBuilder(
                builder: (context, c) => Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final swatch in colors.entries)
                      SizedBox(
                        height: 34,
                        width: (c.maxWidth - 30) / 6,
                        child: Tooltip(
                          message: swatch.key,
                          child: InkWell(
                            key: ValueKey('font-color-${swatch.key}'),
                            onTap: () => select(swatch.value),
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: Color(swatch.value),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: color == swatch.value
                                      ? blue
                                      : const Color(0x23000000),
                                  width: color == swatch.value ? 2 : .7,
                                ),
                              ),
                              child: color == swatch.value
                                  ? Icon(
                                      Icons.check,
                                      size: 19,
                                      color:
                                          Color(swatch.value)
                                                  .computeLuminance() >
                                              .28
                                          ? ink
                                          : Colors.white,
                                    )
                                  : null,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('record-font-hex'),
                controller: field,
                autocorrect: false,
                enableSuggestions: false,
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp('[a-fA-F0-9]')),
                  LengthLimitingTextInputFormatter(6),
                ],
                decoration: InputDecoration(
                  isDense: true,
                  prefixText: '# ',
                  hintText: '自定义色值',
                  errorText: invalid ? '请输入 6 位色值，如 2C649B' : null,
                  suffixIcon: Icon(
                    Icons.circle,
                    size: 18,
                    color: color == null ? widget.foreground : Color(color!),
                  ),
                ),
                onChanged: (value) => setState(() {
                  invalid = value.isNotEmpty && value.length != 6;
                  if (!invalid) {
                    color = value.isEmpty
                        ? null
                        : 0xff000000 | int.parse(value, radix: 16);
                  }
                }),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('取消'),
                    ),
                  ),
                  Expanded(
                    child: FilledButton(
                      onPressed: invalid
                          ? null
                          : () => Navigator.pop(
                              context,
                              RecordFont(size: size, color: color),
                            ),
                      child: const Text('应用'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
