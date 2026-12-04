import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/ui/theme/app_theme.dart';
import '../../domain/entities/mesh_status.dart';
import '../cubit/mesh_cubit.dart';

/// Gradient card on the home screen: radio state, neighbours, carried
/// packets. Pulses like a radar while searching. [onTap] (e.g. open the
/// transfer-speed page) is offered while the mesh is running.
class MeshStatusCard extends StatelessWidget {
  const MeshStatusCard({super.key, this.onTap});

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<MeshCubit, MeshViewState>(
      builder: (context, vs) {
        final s = vs.status;
        final palette = context.palette;
        final (title, subtitle, searching, problem, canStart) = switch (s.state) {
          MeshState.running when s.neighborCount == 0 => (
              'Looking for nearby phones',
              'Keep Bluetooth on — messages wait safely until a path appears',
              true,
              false,
              false,
            ),
          MeshState.running => (
              '${s.neighborCount} phone${s.neighborCount == 1 ? '' : 's'} in range',
              s.bufferedPackets > 0
                  ? 'Mesh active · carrying ${s.bufferedPackets} packet'
                      '${s.bufferedPackets == 1 ? '' : 's'} for others'
                  : 'Mesh active · messages can hop through them',
              false,
              false,
              false,
            ),
          MeshState.starting => ('Starting mesh…', 'Turning on Bluetooth LE', true, false, false),
          MeshState.bluetoothOff => (
              'Bluetooth is off',
              'Turn it on to join the mesh',
              false,
              true,
              false,
            ),
          MeshState.permissionDenied => (
              'Permission needed',
              'Allow "Nearby devices" to find other phones',
              false,
              true,
              true,
            ),
          MeshState.unsupported => (
              'Bluetooth LE not supported',
              'This device cannot join the mesh',
              false,
              true,
              false,
            ),
          MeshState.stopped => ('Mesh paused', 'Tap start to go online', false, true, true),
        };

        final gradient = problem
            ? const LinearGradient(colors: [Color(0xFFFF7A7A), Color(0xFFFF9F6B)])
            : palette.brandGradient;

        final card = AnimatedContainer(
          duration: const Duration(milliseconds: 300),
          margin: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          padding: const EdgeInsets.fromLTRB(16, 14, 14, 14),
          decoration: BoxDecoration(
            gradient: gradient,
            borderRadius: BorderRadius.circular(24),
            boxShadow: [
              BoxShadow(
                color: (problem ? const Color(0xFFFF7A7A) : const Color(0xFF7B61FF))
                    .withValues(alpha: 0.3),
                blurRadius: 20,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: Row(
            children: [
              _Radar(active: searching, problem: problem, count: s.neighborCount),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      vs.error ?? subtitle,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.88),
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
              if (canStart)
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: const Color(0xFFE85D5D),
                    minimumSize: const Size(0, 40),
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                  ),
                  onPressed: () => context.read<MeshCubit>().start(),
                  child: const Text('Start'),
                ),
              if (onTap != null && s.state == MeshState.running)
                Icon(Icons.chevron_right_rounded, color: Colors.white.withValues(alpha: 0.88)),
            ],
          ),
        );
        if (onTap == null || s.state != MeshState.running) return card;
        return Semantics(
          button: true,
          label: 'Transfer speed',
          child: GestureDetector(onTap: onTap, child: card),
        );
      },
    );
  }
}

class _Radar extends StatefulWidget {
  const _Radar({required this.active, required this.problem, required this.count});
  final bool active;
  final bool problem;
  final int count;

  @override
  State<_Radar> createState() => _RadarState();
}

class _RadarState extends State<_Radar> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  );

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(_Radar old) {
    super.didUpdateWidget(old);
    _sync();
  }

  void _sync() {
    if (widget.active && !_c.isAnimating) {
      _c.repeat();
    } else if (!widget.active && _c.isAnimating) {
      _c.stop();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final icon = widget.problem
        ? Icons.bluetooth_disabled_rounded
        : widget.count > 0
            ? Icons.hub_rounded
            : Icons.bluetooth_searching_rounded;
    return SizedBox.square(
      dimension: 48,
      child: AnimatedBuilder(
        animation: _c,
        builder: (_, child) => CustomPaint(
          painter: _RingsPainter(widget.active ? _c.value : -1),
          child: child,
        ),
        child: Center(
          child: Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.22),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, color: Colors.white, size: 20),
          ),
        ),
      ),
    );
  }
}

class _RingsPainter extends CustomPainter {
  _RingsPainter(this.t);
  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    if (t < 0) return;
    final c = size.center(Offset.zero);
    for (var i = 0; i < 2; i++) {
      final p = (t + i * 0.5) % 1;
      canvas.drawCircle(
        c,
        18 + p * (size.width / 2 + 6 - 18),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = Colors.white.withValues(alpha: max(0, 0.6 * (1 - p))),
      );
    }
  }

  @override
  bool shouldRepaint(_RingsPainter old) => old.t != t;
}
