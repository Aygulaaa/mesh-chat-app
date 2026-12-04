import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/ui/theme/app_theme.dart';
import '../../../../core/ui/widgets/common.dart';
import '../cubit/identity_cubit.dart';

class OnboardingPage extends StatefulWidget {
  const OnboardingPage({super.key, this.error});
  final String? error;

  @override
  State<OnboardingPage> createState() => _OnboardingPageState();
}

class _OnboardingPageState extends State<OnboardingPage>
    with SingleTickerProviderStateMixin {
  final _controller = TextEditingController();
  late final AnimationController _float = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 4),
  )..repeat();

  static const _floaters = [
    ('assets/stickers/mood/smiling_face_with_hearts.png', -0.32, 0.10, 78.0),
    ('assets/stickers/animals/panda.png', 0.30, 0.04, 84.0),
    ('assets/stickers/vibes/sparkles.png', 0.02, 0.0, 54.0),
    ('assets/stickers/animals/rabbit_face.png', -0.28, 0.32, 64.0),
    ('assets/stickers/vibes/rocket.png', 0.33, 0.30, 70.0),
  ];

  @override
  void dispose() {
    _controller.dispose();
    _float.dispose();
    super.dispose();
  }

  void _submit() => context.read<IdentityCubit>().create(_controller.text);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final size = MediaQuery.sizeOf(context);
    return Scaffold(
      body: Stack(
        children: [
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(gradient: context.palette.chatBackground),
            ),
          ),
          // Floating 3D stickers.
          SizedBox(
            height: size.height * 0.45,
            child: AnimatedBuilder(
              animation: _float,
              builder: (_, _) => Stack(
                children: [
                  for (var i = 0; i < _floaters.length; i++)
                    Align(
                      alignment: Alignment(
                        _floaters[i].$2 * 2.4,
                        -0.6 + _floaters[i].$3 * 3,
                      ),
                      child: Transform.translate(
                        offset: Offset(
                          0,
                          sin((_float.value * 2 * pi) + i * 1.3) * 8,
                        ),
                        child: Transform.rotate(
                          angle: sin((_float.value * 2 * pi) + i) * 0.08,
                          child: Image.asset(_floaters[i].$1, width: _floaters[i].$4),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          SafeArea(
            child: Align(
              alignment: Alignment.bottomCenter,
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                child: ConstrainedBox(
                  // Keep the card phone-width on tablets and in landscape.
                  constraints: const BoxConstraints(maxWidth: 480),
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.surfaceContainerLowest,
                      borderRadius: BorderRadius.circular(32),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.08),
                          blurRadius: 30,
                          offset: const Offset(0, 12),
                        ),
                      ],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ShaderMask(
                          shaderCallback: (r) =>
                              context.palette.brandGradient.createShader(r),
                          child: Text(
                            'Mesh Chat',
                            style: theme.textTheme.headlineLarge
                                ?.copyWith(color: Colors.white),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Chat with people around you — no internet, no SIM, '
                          'no servers. Messages hop from phone to phone over '
                          'Bluetooth and only your friend can read them.',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: context.palette.subtle,
                            height: 1.4,
                          ),
                        ),
                        const SizedBox(height: 16),
                        const Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            _Feature(icon: Icons.lock_rounded, label: 'End-to-end encrypted'),
                            _Feature(icon: Icons.hub_rounded, label: 'Multi-hop mesh'),
                            _Feature(icon: Icons.mic_rounded, label: 'Voice, photo, video'),
                          ],
                        ),
                        const SizedBox(height: 22),
                        TextField(
                          controller: _controller,
                          maxLength: 32,
                          textInputAction: TextInputAction.done,
                          textCapitalization: TextCapitalization.words,
                          onSubmitted: (_) => _submit(),
                          decoration: InputDecoration(
                            labelText: 'Your name',
                            prefixIcon: const Icon(Icons.person_rounded),
                            errorText: widget.error,
                          ),
                        ),
                        const SizedBox(height: 8),
                        GradientButton(
                          label: 'Create my keys & start',
                          icon: Icons.key_rounded,
                          onPressed: _submit,
                        ),
                        const SizedBox(height: 10),
                        Text(
                          'Your encryption keys are generated on this phone and '
                          'never leave it.',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodySmall
                              ?.copyWith(color: context.palette.subtle),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Feature extends StatelessWidget {
  const _Feature({required this.icon, required this.label});
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: scheme.primary.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: scheme.primary),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}
