import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../core/ui/theme/app_theme.dart';
import '../../domain/entities/assistant_message.dart';
import '../../domain/safety/safety.dart';

/// Renders the small Markdown subset small models produce: `**bold**`,
/// bullet and numbered lists, headings. Anything else is shown as text.
class SimpleMarkdown extends StatelessWidget {
  const SimpleMarkdown(this.text, {super.key, this.style});
  final String text;
  final TextStyle? style;

  static final _bold = RegExp(r'\*\*(.+?)\*\*');

  List<InlineSpan> _inline(String line, TextStyle base) {
    final spans = <InlineSpan>[];
    var last = 0;
    for (final m in _bold.allMatches(line)) {
      if (m.start > last) spans.add(TextSpan(text: line.substring(last, m.start)));
      spans.add(TextSpan(text: m.group(1), style: base.copyWith(fontWeight: FontWeight.w700)));
      last = m.end;
    }
    if (last < line.length) spans.add(TextSpan(text: line.substring(last)));
    return spans;
  }

  @override
  Widget build(BuildContext context) {
    final base = style ?? DefaultTextStyle.of(context).style;
    final spans = <InlineSpan>[];
    final lines = text.split('\n');
    for (var i = 0; i < lines.length; i++) {
      var line = lines[i];
      var lineStyle = base;
      final heading = RegExp(r'^#{1,6}\s+').firstMatch(line);
      if (heading != null) {
        line = line.substring(heading.end);
        lineStyle = base.copyWith(fontWeight: FontWeight.w800);
      }
      line = line.replaceFirstMapped(RegExp(r'^(\s*)[*-]\s+'), (m) => '${m[1]}• ');
      spans.add(TextSpan(style: lineStyle, children: _inline(line, lineStyle)));
      if (i < lines.length - 1) spans.add(const TextSpan(text: '\n'));
    }
    return SelectableText.rich(TextSpan(style: base, children: spans));
  }
}

/// Shown above an answer whenever the question looks like an emergency —
/// decided by [detectEmergency], not by the model.
class EmergencyBanner extends StatelessWidget {
  const EmergencyBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final danger = context.palette.danger;
    Widget number(String label, (String, String) n) => Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Row(
            children: [
              SizedBox(width: 92, child: Text(label, style: const TextStyle(fontWeight: FontWeight.w600))),
              Text('${n.$1}  ·  ${n.$2} mobile',
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
            ],
          ),
        );
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: danger.withValues(alpha: 0.12),
        border: Border.all(color: danger.withValues(alpha: 0.6)),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.emergency_rounded, color: danger, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Call emergency services first',
                  style: TextStyle(color: danger, fontWeight: FontWeight.w800, fontSize: 15),
                ),
              ),
            ],
          ),
          number('Ambulance', EmergencyNumbers.ambulance),
          number('Fire', EmergencyNumbers.fire),
          number('Police', EmergencyNumbers.police),
          number('Gas', EmergencyNumbers.gas),
          const SizedBox(height: 6),
          const Text('No signal? Alert people nearby with the mesh chat.',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }
}

/// "Sources: Title › Section" chips under an answer.
class SourceChips extends StatelessWidget {
  const SourceChips({super.key, required this.sources, required this.onOpen});
  final List<SourceRef> sources;
  final ValueChanged<SourceRef> onOpen;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text('Sources:', style: TextStyle(fontSize: 12, color: context.palette.subtle)),
          for (final s in sources)
            ActionChip(
              visualDensity: VisualDensity.compact,
              avatar: const Icon(Icons.menu_book_rounded, size: 16),
              label: Text(s.label, style: const TextStyle(fontSize: 12)),
              onPressed: () => onOpen(s),
            ),
        ],
      ),
    );
  }
}

/// A key–value line for settings and debug screens.
class InfoRow extends StatelessWidget {
  const InfoRow(this.label, this.value, {super.key});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          children: [
            Expanded(child: Text(label, style: TextStyle(color: context.palette.subtle))),
            Text(value, style: const TextStyle(fontWeight: FontWeight.w700)),
          ],
        ),
      );
}

/// Copies [text] and confirms with a snackbar.
Future<void> copyWithToast(BuildContext context, String text, String what) async {
  final messenger = ScaffoldMessenger.of(context);
  await Clipboard.setData(ClipboardData(text: text));
  messenger.showSnackBar(SnackBar(content: Text('$what copied')));
}

/// Section header used on AI screens.
class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
        child: Text(
          text.toUpperCase(),
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.2,
            color: context.palette.subtle,
          ),
        ),
      );
}
