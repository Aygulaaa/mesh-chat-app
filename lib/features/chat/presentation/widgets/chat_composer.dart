import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import '../../../../core/constants/mesh_constants.dart';
import '../../../../core/ui/theme/app_theme.dart';
import '../../../../core/ui/widgets/common.dart';

class ChatComposer extends StatefulWidget {
  const ChatComposer({
    super.key,
    required this.onSendText,
    required this.onAttach,
    required this.stickersOpen,
    required this.onToggleStickers,
    required this.onStartRecording,
    required this.onStopRecording,
    required this.recordingSince,
    required this.level,
    required this.focusNode,
  });

  final Future<bool> Function(String text) onSendText;
  final VoidCallback onAttach;
  final bool stickersOpen;
  final VoidCallback onToggleStickers;
  final VoidCallback onStartRecording;
  final void Function({required bool send}) onStopRecording;
  final DateTime? recordingSince;
  final double level;
  final FocusNode focusNode;

  @override
  State<ChatComposer> createState() => _ChatComposerState();
}

class _ChatComposerState extends State<ChatComposer> {
  final _controller = TextEditingController();
  bool _hasText = false;

  @override
  void initState() {
    super.initState();
    _controller.addListener(() {
      final has = _controller.text.trim().isNotEmpty;
      if (has != _hasText) setState(() => _hasText = has);
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _controller.text;
    if (text.trim().isEmpty) return;
    _controller.clear();
    final ok = await widget.onSendText(text);
    if (!ok && mounted) _controller.text = text; // give it back on error
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final recording = widget.recordingSince != null;

    return Container(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow.withValues(alpha: 0.96),
        border: Border(
          top: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.3)),
        ),
      ),
      child: SafeArea(
        top: false,
        bottom: !widget.stickersOpen,
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 220),
          transitionBuilder: (c, a) => FadeTransition(
            opacity: a,
            child: SizeTransition(sizeFactor: a, child: c),
          ),
          child: recording
              ? _RecordingBar(
                  key: const ValueKey('rec'),
                  since: widget.recordingSince!,
                  level: widget.level,
                  onCancel: () => widget.onStopRecording(send: false),
                  onSend: () => widget.onStopRecording(send: true),
                )
              : Row(
                  key: const ValueKey('input'),
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: Container(
                        decoration: BoxDecoration(
                          color: scheme.surfaceContainer,
                          borderRadius: BorderRadius.circular(26),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            IconButton(
                              tooltip: widget.stickersOpen ? 'Keyboard' : 'Stickers',
                              onPressed: widget.onToggleStickers,
                              icon: AnimatedSwitcher(
                                duration: const Duration(milliseconds: 180),
                                child: Icon(
                                  widget.stickersOpen
                                      ? Icons.keyboard_rounded
                                      : Icons.emoji_emotions_rounded,
                                  key: ValueKey(widget.stickersOpen),
                                  color: widget.stickersOpen
                                      ? scheme.primary
                                      : context.palette.subtle,
                                ),
                              ),
                            ),
                            Expanded(
                              child: TextField(
                                controller: _controller,
                                focusNode: widget.focusNode,
                                minLines: 1,
                                maxLines: 6,
                                maxLength: MeshConstants.maxMessageChars,
                                textCapitalization: TextCapitalization.sentences,
                                style: const TextStyle(fontSize: 16),
                                decoration: const InputDecoration(
                                  hintText: 'Message',
                                  counterText: '',
                                  filled: false,
                                  border: InputBorder.none,
                                  enabledBorder: InputBorder.none,
                                  focusedBorder: InputBorder.none,
                                  contentPadding: EdgeInsets.symmetric(vertical: 13),
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: 'Attach',
                              onPressed: widget.onAttach,
                              icon: Transform.rotate(
                                angle: pi / 4,
                                child: Icon(Icons.attach_file_rounded,
                                    color: context.palette.subtle),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 180),
                      transitionBuilder: (c, a) =>
                          ScaleTransition(scale: a, child: c),
                      child: _hasText
                          ? GradientIconButton(
                              key: const ValueKey('send'),
                              icon: Icons.send_rounded,
                              onPressed: _send,
                            )
                          : GradientIconButton(
                              key: const ValueKey('mic'),
                              icon: Icons.mic_rounded,
                              onPressed: widget.onStartRecording,
                            ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}

class _RecordingBar extends StatefulWidget {
  const _RecordingBar({
    super.key,
    required this.since,
    required this.level,
    required this.onCancel,
    required this.onSend,
  });

  final DateTime since;
  final double level;
  final VoidCallback onCancel;
  final VoidCallback onSend;

  @override
  State<_RecordingBar> createState() => _RecordingBarState();
}

class _RecordingBarState extends State<_RecordingBar>
    with SingleTickerProviderStateMixin {
  late final Timer _clock;
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat(reverse: true);
  final List<double> _history = List.filled(28, 0.0, growable: true);

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (!mounted) return;
      setState(() {
        _history
          ..removeAt(0)
          ..add(widget.level);
      });
    });
  }

  @override
  void dispose() {
    _clock.cancel();
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final scheme = Theme.of(context).colorScheme;
    final elapsed = DateTime.now().difference(widget.since).inMilliseconds;
    return Row(
      children: [
        IconButton(
          tooltip: 'Discard',
          onPressed: widget.onCancel,
          icon: Icon(Icons.delete_outline_rounded, color: palette.danger),
        ),
        Expanded(
          child: Container(
            height: 48,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              color: scheme.surfaceContainer,
              borderRadius: BorderRadius.circular(26),
            ),
            child: Row(
              children: [
                FadeTransition(
                  opacity: _pulse,
                  child: Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      color: palette.danger,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  formatDuration(elapsed),
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  // Only as many level bars as fit (5 px each), newest on the
                  // right, so narrow phones never overflow.
                  child: LayoutBuilder(
                    builder: (context, c) {
                      final fit = (c.maxWidth / 5).floor().clamp(0, _history.length);
                      return Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          for (final v in _history.skip(_history.length - fit))
                            AnimatedContainer(
                              duration: const Duration(milliseconds: 100),
                              width: 3,
                              height: 4 + v * 26,
                              margin: const EdgeInsets.symmetric(horizontal: 1),
                              decoration: BoxDecoration(
                                color: scheme.primary.withValues(alpha: 0.4 + v * 0.6),
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 8),
        GradientIconButton(icon: Icons.send_rounded, onPressed: widget.onSend),
      ],
    );
  }
}

/// Bottom sheet with the attachment options.
Future<void> showAttachSheet(
  BuildContext context, {
  required VoidCallback onGallery,
  required VoidCallback onCamera,
  required VoidCallback onVideo,
  required VoidCallback onRecordVideo,
  required VoidCallback onFile,
}) {
  return showModalBottomSheet<void>(
    context: context,
    // Lets the sheet grow past 9/16 of the screen and scroll in landscape.
    isScrollControlled: true,
    useSafeArea: true,
    builder: (ctx) {
      Widget option(IconData icon, String label, List<Color> colors, VoidCallback onTap) {
        return InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: () {
            Navigator.pop(ctx);
            onTap();
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 60,
                  height: 60,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: colors,
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(20),
                    boxShadow: [
                      BoxShadow(
                        color: colors.last.withValues(alpha: 0.35),
                        blurRadius: 12,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                  child: Icon(icon, color: Colors.white, size: 28),
                ),
                const SizedBox(height: 8),
                Text(
                  label,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(ctx).textTheme.labelMedium,
                ),
              ],
            ),
          ),
        );
      }

      final options = [
        option(Icons.photo_library_rounded, 'Photo',
            const [Color(0xFF7B61FF), Color(0xFF3D8BFF)], onGallery),
        option(Icons.photo_camera_rounded, 'Camera',
            const [Color(0xFFFF8A65), Color(0xFFFF5E9C)], onCamera),
        option(Icons.video_library_rounded, 'Video',
            const [Color(0xFFEF5350), Color(0xFFFF8A65)], onVideo),
        option(Icons.videocam_rounded, 'Record video',
            const [Color(0xFFB06AB3), Color(0xFF4568DC)], onRecordVideo),
        option(Icons.insert_drive_file_rounded, 'File',
            const [Color(0xFF00C6A7), Color(0xFF1E9AFE)], onFile),
      ];

      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Tiles take their natural height, so large text or a narrow
                // phone cannot overflow them. Wide screens show one row.
                LayoutBuilder(
                  builder: (context, c) {
                    final columns = c.maxWidth >= 480 ? options.length : 3;
                    final tile = c.maxWidth / columns;
                    return Wrap(
                      alignment: WrapAlignment.center,
                      children: [
                        for (final o in options) SizedBox(width: tile, child: o),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 8),
                Text(
                  'Over Bluetooth files travel at ~10–20 KB/s per hop. Photos and '
                  'videos are compressed automatically · max '
                  '${MeshConstants.maxAttachmentBytes ~/ 1024 ~/ 1024} MB.',
                  textAlign: TextAlign.center,
                  style: Theme.of(ctx)
                      .textTheme
                      .bodySmall
                      ?.copyWith(color: context.palette.subtle),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}
