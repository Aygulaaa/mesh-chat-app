import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import 'package:open_filex/open_filex.dart';

import '../../../../core/constants/mesh_constants.dart';
import '../../../../core/ui/theme/app_theme.dart';
import '../../../../core/ui/widgets/common.dart';
import '../../domain/entities/chat_message.dart';
import '../pages/media_viewer_pages.dart';

/// Ring showing how much of an attachment has travelled.
class TransferProgress extends StatelessWidget {
  const TransferProgress({
    super.key,
    required this.attachment,
    this.color = Colors.white,
    this.size = 48,
  });

  final Attachment attachment;
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final p = attachment.progress.clamp(0.0, 1.0);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.35),
        shape: BoxShape.circle,
      ),
      padding: const EdgeInsets.all(6),
      child: Stack(
        alignment: Alignment.center,
        children: [
          TweenAnimationBuilder<double>(
            tween: Tween(end: p),
            duration: const Duration(milliseconds: 400),
            builder: (_, v, _) => CircularProgressIndicator(
              value: v == 0 ? null : v,
              strokeWidth: 3,
              color: color,
              backgroundColor: color.withValues(alpha: 0.2),
            ),
          ),
          // At 0 the ring spins (preparing / waiting for a path): no "0%".
          if (p > 0)
            Text(
              // Floor, not round: 99.6 % must not read "100%" while the last
              // chunk is still missing.
              '${(p * 100).floor()}%',
              style: TextStyle(
                color: color,
                fontSize: size * 0.22,
                fontWeight: FontWeight.w800,
              ),
            ),
        ],
      ),
    );
  }
}

/// Whether a still-moving outgoing transfer should show its progress ring.
bool _showProgress(Attachment a) =>
    a.status == AttachmentStatus.receiving ||
    (a.status == AttachmentStatus.uploading && a.progress < 1);

// ============================================================================
// Photo
// ============================================================================

class ImageContent extends StatelessWidget {
  const ImageContent({super.key, required this.attachment, this.maxWidth = 260});

  final Attachment attachment;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final a = attachment;
    final width = maxWidth;
    final height = (width / a.aspectRatio).clamp(120.0, 340.0);
    final ready = a.isComplete || a.status == AttachmentStatus.uploading;
    final path = a.localPath;

    Widget picture;
    if (ready && path != null) {
      picture = Hero(
        tag: 'media-${a.transferId}',
        child: Image.file(
          File(path),
          width: width,
          height: height,
          fit: BoxFit.cover,
          cacheWidth: (width * MediaQuery.devicePixelRatioOf(context)).round(),
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => _ThumbPlaceholder(a, width, height),
        ),
      );
    } else {
      picture = _ThumbPlaceholder(a, width, height);
    }

    return GestureDetector(
      onTap: ready && path != null
          ? () => Navigator.of(context).push(ImageViewerPage.route(a))
          : null,
      child: Stack(
        alignment: Alignment.center,
        children: [
          picture,
          if (_showProgress(a)) TransferProgress(attachment: a),
        ],
      ),
    );
  }
}

/// The tiny preview from the manifest, blurred, shown until the file lands.
class _ThumbPlaceholder extends StatelessWidget {
  const _ThumbPlaceholder(this.a, this.width, this.height);
  final Attachment a;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final thumb = a.thumbnail;
    return SizedBox(
      width: width,
      height: height,
      child: thumb == null
          ? ColoredBox(
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              child: Icon(Icons.image_rounded, color: context.palette.subtle),
            )
          : ImageFiltered(
              imageFilter: ImageFilter.blur(sigmaX: 8, sigmaY: 8),
              child: Image.memory(thumb, fit: BoxFit.cover, gaplessPlayback: true),
            ),
    );
  }
}

// ============================================================================
// Video
// ============================================================================

class VideoContent extends StatelessWidget {
  const VideoContent({super.key, required this.attachment, this.maxWidth = 260});

  final Attachment attachment;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final a = attachment;
    final width = maxWidth;
    final height = (width / a.aspectRatio).clamp(140.0, 340.0);
    final playable = a.localPath != null &&
        (a.isComplete || a.status == AttachmentStatus.uploading);
    final thumb = a.thumbnail;
    // The manifest preview is tiny (≤ maxThumbnailBytes) and is blurred to
    // hide that. Once the video is here it is replaced by a sharp poster.
    final isTinyPreview =
        thumb != null && thumb.length <= MeshConstants.maxThumbnailBytes;

    return GestureDetector(
      onTap: playable
          ? () => Navigator.of(context).push(VideoPlayerPage.route(a))
          : null,
      child: Stack(
        alignment: Alignment.center,
        children: [
          SizedBox(
            width: width,
            height: height,
            child: thumb == null
                ? const ColoredBox(color: Colors.black87)
                : isTinyPreview
                    ? ImageFiltered(
                        imageFilter: ImageFilter.blur(sigmaX: 3, sigmaY: 3),
                        child: Image.memory(thumb,
                            fit: BoxFit.cover, gaplessPlayback: true),
                      )
                    : Image.memory(thumb,
                        fit: BoxFit.cover, gaplessPlayback: true),
          ),
          if (_showProgress(a))
            TransferProgress(attachment: a)
          else
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.45),
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white70, width: 1.5),
              ),
              child: const Icon(Icons.play_arrow_rounded,
                  color: Colors.white, size: 34),
            ),
          Positioned(
            left: 8,
            bottom: 8,
            child: _Chip(
              icon: Icons.videocam_rounded,
              text: '${formatDuration(a.durationMs)} · ${formatBytes(a.sizeBytes)}',
            ),
          ),
        ],
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: Colors.white),
          const SizedBox(width: 4),
          Text(text,
              style: const TextStyle(color: Colors.white, fontSize: 11.5)),
        ],
      ),
    );
  }
}

// ============================================================================
// Voice note
// ============================================================================

class AudioContent extends StatefulWidget {
  const AudioContent({
    super.key,
    required this.attachment,
    required this.foreground,
    required this.accent,
  });

  final Attachment attachment;
  final Color foreground;
  final Color accent;

  @override
  State<AudioContent> createState() => _AudioContentState();
}

class _AudioContentState extends State<AudioContent> {
  /// Only one voice note plays at a time across the app.
  static AudioPlayer? _current;

  AudioPlayer? _player;
  final List<StreamSubscription<dynamic>> _subs = [];
  bool _playing = false;
  double _position = 0; // 0..1

  Future<void> _toggle() async {
    final path = widget.attachment.localPath;
    if (path == null) return;
    var player = _player;
    if (player == null) {
      player = _player = AudioPlayer();
      await player.setFilePath(path);
      _subs
        ..add(player.playerStateStream.listen((s) {
          if (s.processingState == ProcessingState.completed) {
            player!
              ..pause()
              ..seek(Duration.zero);
            if (mounted) setState(() => _position = 0);
          }
          if (mounted) setState(() => _playing = s.playing);
        }))
        ..add(player.positionStream.listen((pos) {
          final total = player!.duration?.inMilliseconds ??
              widget.attachment.durationMs;
          if (total > 0 && mounted) {
            setState(() => _position = pos.inMilliseconds / total);
          }
        }));
    }
    if (player.playing) {
      await player.pause();
    } else {
      if (_current != player) await _current?.pause();
      _current = player;
      unawaited(player.play());
    }
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    if (_current == _player) _current = null;
    _player?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.attachment;
    final ready = a.isComplete || a.status == AttachmentStatus.uploading;
    final fg = widget.foreground;
    final wave = a.waveform ?? List<int>.filled(40, 60);

    return SizedBox(
      width: 230,
      child: Row(
        children: [
          GestureDetector(
            onTap: ready ? _toggle : null,
            child: Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: widget.accent,
                shape: BoxShape.circle,
              ),
              child: ready
                  ? Icon(
                      _playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                      color: widget.accent.computeLuminance() > 0.5
                          ? Colors.black87
                          : Colors.white,
                      size: 28,
                    )
                  : Padding(
                      padding: const EdgeInsets.all(10),
                      child: CircularProgressIndicator(
                        strokeWidth: 2.6,
                        value: a.progress == 0 ? null : a.progress,
                        color: Colors.white,
                      ),
                    ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  height: 28,
                  child: CustomPaint(
                    size: Size.infinite,
                    painter: _WaveformPainter(
                      samples: wave,
                      progress: _position,
                      played: fg,
                      rest: fg.withValues(alpha: 0.35),
                    ),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  ready
                      ? formatDuration(a.durationMs)
                      : 'Receiving… ${(a.progress * 100).floor()}%',
                  style: TextStyle(color: fg.withValues(alpha: 0.75), fontSize: 12),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _WaveformPainter extends CustomPainter {
  _WaveformPainter({
    required this.samples,
    required this.progress,
    required this.played,
    required this.rest,
  });

  final List<int> samples;
  final double progress;
  final Color played;
  final Color rest;

  @override
  void paint(Canvas canvas, Size size) {
    if (samples.isEmpty) return;
    final n = samples.length;
    final gap = 2.0;
    final barW = max(1.5, (size.width - gap * (n - 1)) / n);
    final paint = Paint()..strokeCap = StrokeCap.round;
    for (var i = 0; i < n; i++) {
      final v = max(0.12, samples[i] / 255);
      final h = v * size.height;
      final x = i * (barW + gap) + barW / 2;
      paint
        ..color = (i / n) <= progress ? played : rest
        ..strokeWidth = barW;
      canvas.drawLine(
        Offset(x, (size.height - h) / 2),
        Offset(x, (size.height + h) / 2),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_WaveformPainter old) =>
      old.progress != progress || old.samples != samples;
}

// ============================================================================
// File
// ============================================================================

class FileContent extends StatelessWidget {
  const FileContent({
    super.key,
    required this.attachment,
    required this.foreground,
  });

  final Attachment attachment;
  final Color foreground;

  static (IconData, Color) _iconFor(String name, String mime) {
    final ext = name.split('.').last.toLowerCase();
    if (mime.startsWith('audio/')) return (Icons.music_note_rounded, const Color(0xFFFF8A65));
    if (mime.startsWith('video/')) return (Icons.movie_rounded, const Color(0xFFEF5350));
    if (mime.startsWith('image/')) return (Icons.image_rounded, const Color(0xFF26A69A));
    return switch (ext) {
      'pdf' => (Icons.picture_as_pdf_rounded, const Color(0xFFE53935)),
      'zip' || 'rar' || '7z' => (Icons.folder_zip_rounded, const Color(0xFFFFA000)),
      'doc' || 'docx' || 'txt' || 'md' => (Icons.description_rounded, const Color(0xFF1E88E5)),
      'xls' || 'xlsx' || 'csv' => (Icons.table_chart_rounded, const Color(0xFF43A047)),
      'ppt' || 'pptx' => (Icons.slideshow_rounded, const Color(0xFFFB8C00)),
      'apk' => (Icons.android_rounded, const Color(0xFF7CB342)),
      _ => (Icons.insert_drive_file_rounded, const Color(0xFF7B61FF)),
    };
  }

  @override
  Widget build(BuildContext context) {
    final a = attachment;
    final (icon, color) = _iconFor(a.fileName, a.mime);
    final ready = a.isComplete || a.status == AttachmentStatus.uploading;
    final moving = _showProgress(a);

    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: ready && a.localPath != null
          ? () async {
              final r = await OpenFilex.open(a.localPath!);
              if (r.type != ResultType.done && context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('No app can open this file: ${r.message}')),
                );
              }
            }
          : null,
      child: SizedBox(
        width: 240,
        child: Row(
          children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(14),
              ),
              child: moving
                  ? Padding(
                      padding: const EdgeInsets.all(11),
                      child: CircularProgressIndicator(
                        strokeWidth: 2.6,
                        value: a.progress == 0 ? null : a.progress,
                        color: Colors.white,
                      ),
                    )
                  : Icon(icon, color: Colors.white),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    a.fileName,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: foreground,
                      fontWeight: FontWeight.w700,
                      fontSize: 14,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    moving
                        ? '${formatBytes((a.sizeBytes * a.progress).round())} / ${formatBytes(a.sizeBytes)}'
                        : formatBytes(a.sizeBytes),
                    style: TextStyle(
                      color: foreground.withValues(alpha: 0.7),
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
