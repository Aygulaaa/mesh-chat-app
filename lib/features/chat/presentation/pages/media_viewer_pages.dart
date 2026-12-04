import 'dart:io';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../../../../core/ui/widgets/common.dart';
import '../../domain/entities/chat_message.dart';

/// Full-screen photo with pinch-zoom; the Hero tag matches the bubble.
class ImageViewerPage extends StatelessWidget {
  const ImageViewerPage({super.key, required this.attachment});
  final Attachment attachment;

  static Route<void> route(Attachment a) => PageRouteBuilder(
        opaque: false,
        barrierColor: Colors.black,
        pageBuilder: (_, _, _) => ImageViewerPage(attachment: a),
        transitionsBuilder: (_, anim, _, child) =>
            FadeTransition(opacity: anim, child: child),
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        title: Text(
          '${attachment.width}×${attachment.height} · '
          '${formatBytes(attachment.sizeBytes)}',
          style: const TextStyle(color: Colors.white70, fontSize: 14),
        ),
      ),
      body: GestureDetector(
        onVerticalDragEnd: (d) {
          if ((d.primaryVelocity ?? 0).abs() > 600) Navigator.pop(context);
        },
        child: Center(
          child: InteractiveViewer(
            maxScale: 5,
            child: Hero(
              tag: 'media-${attachment.transferId}',
              child: Image.file(File(attachment.localPath!)),
            ),
          ),
        ),
      ),
    );
  }
}

class VideoPlayerPage extends StatefulWidget {
  const VideoPlayerPage({super.key, required this.attachment});
  final Attachment attachment;

  static Route<void> route(Attachment a) =>
      MaterialPageRoute(builder: (_) => VideoPlayerPage(attachment: a));

  @override
  State<VideoPlayerPage> createState() => _VideoPlayerPageState();
}

class _VideoPlayerPageState extends State<VideoPlayerPage> {
  late final VideoPlayerController _c =
      VideoPlayerController.file(File(widget.attachment.localPath!));
  bool _showControls = true;

  @override
  void initState() {
    super.initState();
    _c.initialize().then((_) {
      if (!mounted) return;
      setState(() {});
      _c.play();
    });
    _c.addListener(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final v = _c.value;
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
      ),
      // SafeArea keeps the time and scrubber clear of the notch and the
      // gesture bar when the phone is turned sideways.
      body: SafeArea(
        child: GestureDetector(
          onTap: () => setState(() => _showControls = !_showControls),
          child: Center(
            child: v.isInitialized
                ? AspectRatio(
                    aspectRatio: v.aspectRatio,
                    child: Stack(
                      alignment: Alignment.bottomCenter,
                      children: [
                        VideoPlayer(_c),
                        AnimatedOpacity(
                          opacity: _showControls ? 1 : 0,
                          duration: const Duration(milliseconds: 200),
                          child: Container(
                            color: Colors.black26,
                            child: Center(
                              child: IconButton.filled(
                                iconSize: 42,
                                style: IconButton.styleFrom(
                                  backgroundColor: Colors.white24,
                                ),
                                onPressed: () =>
                                    v.isPlaying ? _c.pause() : _c.play(),
                                icon: Icon(
                                  v.isPlaying
                                      ? Icons.pause_rounded
                                      : Icons.play_arrow_rounded,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.all(12),
                          child: Row(
                            children: [
                              Text(
                                formatDuration(v.position.inMilliseconds),
                                style: const TextStyle(color: Colors.white),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: VideoProgressIndicator(
                                  _c,
                                  allowScrubbing: true,
                                  colors: const VideoProgressColors(
                                    playedColor: Color(0xFF8A6CFF),
                                    bufferedColor: Colors.white24,
                                    backgroundColor: Colors.white12,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Text(
                                formatDuration(v.duration.inMilliseconds),
                                style: const TextStyle(color: Colors.white),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  )
                : const CircularProgressIndicator(color: Colors.white),
          ),
        ),
      ),
    );
  }
}
