import 'dart:async';

import 'package:flutter/material.dart';

import '../../../../core/ui/theme/app_theme.dart';
import '../../domain/entities/knowledge.dart';
import '../../domain/repositories/ai_repositories.dart';
import '../widgets/ai_widgets.dart';
import '../widgets/settings_group.dart';

/// The offline guide: bundled documents, their state, and Re-index.
class KnowledgePage extends StatelessWidget {
  const KnowledgePage({super.key, required this.repository});
  final KnowledgeRepository repository;

  static IconData _iconFor(String category) => switch (category) {
    'first-aid' => Icons.healing_rounded,
    'emergency' => Icons.emergency_rounded,
    'connectivity' => Icons.cell_tower_rounded,
    _ => Icons.description_outlined,
  };

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<KnowledgeState>(
      stream: repository.watch(),
      initialData: repository.current,
      builder: (context, snap) {
        final k = snap.data!;
        final palette = context.palette;
        final busy = k.status == KnowledgeIndexStatus.indexing;
        return Scaffold(
          appBar: AppBar(title: const Text('Offline guide')),
          body: ListView(
            padding: const EdgeInsets.only(top: 4, bottom: 32),
            children: [
              SettingsGroup(
                footer:
                    'Content ${k.contentHash.isEmpty ? '–' : k.contentHash}. Phones with the same '
                    'guide can ask each other using section references instead of text.',
                children: [
                  SettingsRow(
                    leading: IconTile(switch (k.status) {
                      KnowledgeIndexStatus.ready => Icons.check_rounded,
                      KnowledgeIndexStatus.failed => Icons.error_outline_rounded,
                      _ => Icons.manage_search_rounded,
                    }, color: k.status == KnowledgeIndexStatus.ready ? palette.online : null),
                    title: switch (k.status) {
                      KnowledgeIndexStatus.noEmbedder => 'Search is off',
                      KnowledgeIndexStatus.indexing => 'Preparing the guide',
                      KnowledgeIndexStatus.ready => 'Ready to search',
                      KnowledgeIndexStatus.failed => 'Could not prepare',
                    },
                    subtitle: switch (k.status) {
                      KnowledgeIndexStatus.noEmbedder =>
                        'Add the EmbeddingGemma search model in Assistant settings so answers can cite these pages.',
                      KnowledgeIndexStatus.indexing => '${(k.progress * 100).round()} % · on this phone',
                      KnowledgeIndexStatus.ready => 'Answers cite these documents.',
                      KnowledgeIndexStatus.failed => k.error,
                    },
                    below: busy
                        ? ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: LinearProgressIndicator(value: k.progress, minHeight: 4),
                          )
                        : null,
                    trailing: k.status == KnowledgeIndexStatus.ready || k.status == KnowledgeIndexStatus.failed
                        ? TextButton(onPressed: () => unawaited(repository.reindex()), child: const Text('Re-index'))
                        : null,
                  ),
                ],
              ),
              SettingsGroup(
                header: '${k.docs.length} documents',
                footer:
                    'To add a document, put a Markdown file with a title and sources at the top into '
                    'assets/knowledge/ and rebuild the app.',
                children: [
                  for (final d in k.docs)
                    SettingsRow(
                      leading: IconTile(_iconFor(d.category)),
                      title: d.title,
                      subtitle: [
                        '${d.chunkCount} sections',
                        d.language.toUpperCase(),
                        if (d.lastReviewed.isNotEmpty) 'reviewed ${d.lastReviewed}',
                      ].join(' · '),
                      trailing: Icon(Icons.chevron_right_rounded, color: palette.subtle),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => ChunkViewerPage(title: d.title, chunks: repository.chunksOf(d.path), doc: d),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

/// A document laid out for reading. Opened from a citation, the cited
/// section is highlighted and scrolled into view.
class ChunkViewerPage extends StatefulWidget {
  const ChunkViewerPage({super.key, required this.title, required this.chunks, this.doc, this.highlightId});

  final String title;
  final List<KnowledgeChunk> chunks;
  final KnowledgeDoc? doc;
  final String? highlightId;

  @override
  State<ChunkViewerPage> createState() => _ChunkViewerPageState();
}

class _ChunkViewerPageState extends State<ChunkViewerPage> {
  final _highlightKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    if (widget.highlightId != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final ctx = _highlightKey.currentContext;
        if (ctx != null) {
          Scrollable.ensureVisible(
            ctx,
            duration: const Duration(milliseconds: 350),
            alignment: 0.1,
            curve: Curves.easeOutCubic,
          );
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = context.palette;
    final chunks = widget.chunks;
    return Scaffold(
      appBar: AppBar(title: Text(widget.title, overflow: TextOverflow.ellipsis)),
      body: chunks.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Text(
                  'This section is not in the guide on this phone.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: palette.subtle),
                ),
              ),
            )
          : SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 40),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (widget.doc != null) ...[
                    Text(
                      [
                        widget.doc!.category,
                        if (widget.doc!.lastReviewed.isNotEmpty) 'reviewed ${widget.doc!.lastReviewed}',
                      ].join(' · '),
                      style: TextStyle(color: palette.subtle, fontSize: 13),
                    ),
                    const SizedBox(height: 16),
                  ],
                  for (final c in chunks)
                    _Section(
                      key: c.id == widget.highlightId ? _highlightKey : null,
                      chunk: c,
                      highlighted: c.id == widget.highlightId,
                    ),
                  if (widget.doc != null && widget.doc!.sources.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text('Sources', style: theme.textTheme.titleSmall),
                    for (final s in widget.doc!.sources)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: SelectableText(s, style: TextStyle(fontSize: 13, color: palette.subtle, height: 1.35)),
                      ),
                  ],
                ],
              ),
            ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({super.key, required this.chunk, required this.highlighted});
  final KnowledgeChunk chunk;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final primary = theme.colorScheme.primary;
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: highlighted ? const EdgeInsets.fromLTRB(14, 12, 14, 12) : const EdgeInsets.symmetric(vertical: 4),
      decoration: highlighted
          ? BoxDecoration(
              color: primary.withValues(alpha: 0.07),
              borderRadius: BorderRadius.circular(14),
              border: Border(left: BorderSide(color: primary, width: 3)),
            )
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (highlighted)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                'CITED IN THE ANSWER',
                style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, letterSpacing: 1, color: primary),
              ),
            ),
          Text(chunk.section, style: theme.textTheme.titleMedium),
          const SizedBox(height: 6),
          SimpleMarkdown(chunk.text, style: theme.textTheme.bodyMedium?.copyWith(height: 1.5, fontSize: 15)),
        ],
      ),
    );
  }
}
