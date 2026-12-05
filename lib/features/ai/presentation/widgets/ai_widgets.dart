import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../core/platform/dialer.dart';
import '../../../../core/ui/theme/app_theme.dart';
import '../../domain/entities/assistant_message.dart';
import '../../domain/safety/safety.dart';

/// Renders the small Markdown subset small models produce: `**bold**`,
/// bullet and numbered lists, headings. Anything else is shown as text.
class SimpleMarkdown extends StatelessWidget {
  const SimpleMarkdown(this.text, {super.key, this.style, this.selectable = true});
  final String text;
  final TextStyle? style;

  /// Off while text is still streaming in (cheaper, no selection jumps).
  final bool selectable;

  static final _bold = RegExp(r'\*\*(.+?)\*\*');
  static final _heading = RegExp(r'^#{1,6}\s+');
  static final _bullet = RegExp(r'^(\s*)[*-]\s+');

  List<InlineSpan> _inline(String line, TextStyle base) {
    final spans = <InlineSpan>[];
    var last = 0;
    for (final m in _bold.allMatches(line)) {
      if (m.start > last) spans.add(TextSpan(text: line.substring(last, m.start)));
      spans.add(
        TextSpan(
          text: m.group(1),
          style: base.copyWith(fontWeight: FontWeight.w700),
        ),
      );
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
      final h = _heading.firstMatch(line);
      if (h != null) {
        line = line.substring(h.end);
        lineStyle = base.copyWith(fontWeight: FontWeight.w800);
      }
      line = line.replaceFirstMapped(_bullet, (m) => '${m[1]}•  ');
      spans.add(TextSpan(style: lineStyle, children: _inline(line, lineStyle)));
      if (i < lines.length - 1) spans.add(const TextSpan(text: '\n'));
    }
    final rich = TextSpan(style: base, children: spans);
    return selectable ? SelectableText.rich(rich) : Text.rich(rich);
  }
}

/// Emergency numbers, shown above an answer whenever the question looks
/// like an emergency — decided by [detectEmergency], never by the model.
/// Each number opens the phone app.
class EmergencyCard extends StatelessWidget {
  const EmergencyCard({super.key, this.kinds = const {}});

  /// Detected kinds: the matching service is listed first.
  final Set<EmergencyKind> kinds;

  @override
  Widget build(BuildContext context) {
    final danger = context.palette.danger;
    final services = <(EmergencyKind, String, IconData, (String, String))>[
      (EmergencyKind.medical, 'Ambulance', Icons.medical_services_rounded, EmergencyNumbers.ambulance),
      (EmergencyKind.fire, 'Fire', Icons.local_fire_department_rounded, EmergencyNumbers.fire),
      (EmergencyKind.gas, 'Gas', Icons.gas_meter_rounded, EmergencyNumbers.gas),
      (EmergencyKind.police, 'Police', Icons.local_police_rounded, EmergencyNumbers.police),
    ]..sort((a, b) => (kinds.contains(a.$1) ? 0 : 1).compareTo(kinds.contains(b.$1) ? 0 : 1));

    return Container(
      decoration: BoxDecoration(
        color: danger.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: danger.withValues(alpha: 0.35)),
      ),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Call for help first',
            style: TextStyle(color: danger, fontWeight: FontWeight.w800, fontSize: 15.5, letterSpacing: -0.2),
          ),
          const SizedBox(height: 2),
          Text('Tap a number to open the phone app.', style: TextStyle(fontSize: 12.5, color: context.palette.subtle)),
          const SizedBox(height: 10),
          LayoutBuilder(
            builder: (context, c) {
              final w = (c.maxWidth - 8) / 2;
              return Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final s in services)
                    SizedBox(
                      width: w,
                      child: _NumberTile(
                        label: s.$2,
                        icon: s.$3,
                        mobile: s.$4.$2,
                        landline: s.$4.$1,
                        emphasized: kinds.contains(s.$1),
                      ),
                    ),
                ],
              );
            },
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Icon(Icons.cell_tower_rounded, size: 16, color: context.palette.subtle),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'No signal? Tell people nearby in a mesh chat.',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: context.palette.subtle),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _NumberTile extends StatelessWidget {
  const _NumberTile({
    required this.label,
    required this.icon,
    required this.mobile,
    required this.landline,
    required this.emphasized,
  });

  final String label;
  final IconData icon;
  final String mobile;
  final String landline;
  final bool emphasized;

  Future<void> _dial(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    await HapticFeedback.mediumImpact();
    if (!await const Dialer().dial(mobile)) {
      await Clipboard.setData(ClipboardData(text: mobile));
      messenger.showSnackBar(SnackBar(content: Text('This device can\'t call. $mobile copied.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final danger = context.palette.danger;
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: emphasized ? danger : scheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => _dial(context),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
          child: Row(
            children: [
              Icon(icon, size: 20, color: emphasized ? Colors.white : danger),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: emphasized ? Colors.white.withValues(alpha: 0.85) : context.palette.subtle,
                      ),
                    ),
                    Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: mobile,
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.5,
                              color: emphasized ? Colors.white : scheme.onSurface,
                            ),
                          ),
                          TextSpan(
                            text: '  $landline',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: emphasized ? Colors.white.withValues(alpha: 0.75) : context.palette.subtle,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Numbered footnotes under an answer: "1  First aid basics · Burns".
class Citations extends StatelessWidget {
  const Citations({super.key, required this.sources, required this.onOpen});
  final List<SourceRef> sources;
  final ValueChanged<SourceRef> onOpen;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final subtle = context.palette.subtle;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Divider(height: 18, color: scheme.outlineVariant.withValues(alpha: 0.4)),
        for (var i = 0; i < sources.length; i++)
          InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => onOpen(sources[i]),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  Container(
                    width: 18,
                    height: 18,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: scheme.primary.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      '${i + 1}',
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: scheme.primary),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: sources[i].title,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          if (sources[i].section.isNotEmpty && sources[i].section != sources[i].title)
                            TextSpan(
                              text: ' · ${sources[i].section}',
                              style: TextStyle(color: subtle),
                            ),
                        ],
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13),
                    ),
                  ),
                  Icon(Icons.chevron_right_rounded, size: 18, color: subtle),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// Three pulsing dots, as in a messenger "typing…" indicator.
class TypingDots extends StatefulWidget {
  const TypingDots({super.key, this.color});
  final Color? color;

  @override
  State<TypingDots> createState() => _TypingDotsState();
}

class _TypingDotsState extends State<TypingDots> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100))
    ..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.color ?? context.palette.subtle;
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _c,
        builder: (_, _) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < 3; i++)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: Opacity(
                  opacity: 0.3 + 0.7 * _pulse((_c.value - i * 0.18) % 1.0),
                  child: Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  static double _pulse(double t) => t < 0.5 ? t * 2 : (1 - t) * 2;
}

/// A key–value line for the metrics screen.
class InfoRow extends StatelessWidget {
  const InfoRow(this.label, this.value, {super.key});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      children: [
        Expanded(
          child: Text(label, style: TextStyle(color: context.palette.subtle)),
        ),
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

/// Small-caps header used on the metrics screen.
class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(22, 20, 22, 8),
    child: Text(
      text.toUpperCase(),
      style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, letterSpacing: 1.1, color: context.palette.subtle),
    ),
  );
}
