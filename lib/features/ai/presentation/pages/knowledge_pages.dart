import 'dart:async';

import 'package:flutter/material.dart';

import '../../../../core/ui/theme/app_theme.dart';
import '../../domain/entities/knowledge.dart';
import '../../domain/repositories/ai_repositories.dart';
import '../widgets/ai_widgets.dart';

/// Lists the bundled documents, the index status and a Re-index button.
class KnowledgePage extends StatelessWidget {
  const KnowledgePage({super.key, required this.repository});
  final KnowledgeRepository repository;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<KnowledgeState>(
      stream: repository.watch(),
      initialData: repository.current,
      builder: (context, snap) {
        final k = snap.data!;
        final indexing = k.status == KnowledgeIndexStatus.indexing;
        return Scaffold(
          appBar: AppBar(
            title: const Text('Knowledge base'),
            actions: [
              TextButton.icon(
                onPressed: indexing || k.status == KnowledgeIndexStatus.noEmbedder
                    ? null
                    : () => unawaited(repository.reindex()),
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Re-index'),
              ),
            ],
          ),
          body: ListView(
            children: [
              _StatusCard(state: k),
              const SectionTitle('Documents'),
              for (final d in k.docs)
                ListTile(
                  leading: const Icon(Icons.description_rounded),
                  title: Text(d.title),
                  subtitle: Text(
                    [d.category, d.language.toUpperCase(), if (d.lastReviewed.isNotEmpty) 'reviewed ${d.lastReviewed}', '${d.chunkCount} sections']
                        .where((s) => s.isNotEmpty)
                        .join(' · '),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                    builder: (_) => ChunkViewerPage(
                      title: d.title,
                      chunks: repository.chunksOf(d.path),
                      doc: d,
                    ),
                  )),
                ),
              Padding(
                padding: const EdgeInsets.all(20),
                child: Text(
                  'To add knowledge, put a Markdown file with front matter in assets/knowledge/ '
                  'and rebuild the app. It is indexed on the next start.',
                  style: TextStyle(fontSize: 12.5, color: context.palette.subtle),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({required this.state});
  final KnowledgeState state;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (icon, text) = switch (state.status) {
      KnowledgeIndexStatus.noEmbedder => (
          Icons.search_off_rounded,
          'Search is off. Import the "EmbeddingGemma 2" model in AI settings so answers can use these documents.'
        ),
      KnowledgeIndexStatus.indexing => (Icons.hourglass_top_rounded, 'Indexing on this phone…'),
      KnowledgeIndexStatus.ready => (Icons.check_circle_rounded, 'Ready. Answers cite these documents.'),
      KnowledgeIndexStatus.failed => (Icons.error_rounded, state.error ?? 'Indexing failed'),
    };
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: theme.colorScheme.primary),
              const SizedBox(width: 10),
              Expanded(child: Text(text)),
            ],
          ),
          if (state.status == KnowledgeIndexStatus.indexing) ...[
            const SizedBox(height: 10),
            LinearProgressIndicator(value: state.progress),
          ],
          const SizedBox(height: 8),
          Text('Content hash ${state.contentHash}',
              style: TextStyle(fontSize: 11, color: context.palette.subtle, fontFamily: 'monospace')),
        ],
      ),
    );
  }
}

/// Shows one chunk (from a source chip) or all chunks of a document.
class ChunkViewerPage extends StatelessWidget {
  const ChunkViewerPage({super.key, required this.title, required this.chunks, this.doc, this.highlightId});

  final String title;
  final List<KnowledgeChunk> chunks;
  final KnowledgeDoc? doc;
  final String? highlightId;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: chunks.isEmpty
          ? const Center(child: Text('This section is not in the knowledge base on this phone.'))
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                for (final c in chunks)
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(16),
                      border: c.id == highlightId
                          ? Border.all(color: theme.colorScheme.primary, width: 1.5)
                          : null,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(c.headingPath.join(' › '), style: theme.textTheme.titleSmall),
                        const SizedBox(height: 8),
                        SimpleMarkdown(c.text, style: theme.textTheme.bodyMedium),
                      ],
                    ),
                  ),
                if (doc != null && doc!.sources.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text('Sources', style: theme.textTheme.titleSmall),
                  for (final s in doc!.sources)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: SelectableText('• $s', style: TextStyle(fontSize: 12.5, color: context.palette.subtle)),
                    ),
                ],
              ],
            ),
    );
  }
}
