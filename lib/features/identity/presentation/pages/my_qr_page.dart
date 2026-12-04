import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../../../core/ui/theme/app_theme.dart';
import '../../../../core/ui/widgets/common.dart';
import '../../domain/entities/user_identity.dart';

/// "My profile": QR contact card + safety number + licenses.
///
/// Scanning the QR in person exchanges public keys out of band, which is
/// what protects against man-in-the-middle relays.
class MyQrPage extends StatelessWidget {
  const MyQrPage({
    super.key,
    required this.identity,
    required this.cardData,
    this.extraTiles = const [],
  });

  final UserIdentity identity;
  final String cardData;

  /// Settings entries composed by the app layer (e.g. AI assistant).
  final List<Widget> extraTiles;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = context.palette;
    return Scaffold(
      appBar: AppBar(title: const Text('My profile')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
        // Phone-width column, centred on tablets and in landscape.
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Column(
              children: [
                Container(
                  padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
                  decoration: BoxDecoration(
                    gradient: palette.brandGradient,
                    borderRadius: BorderRadius.circular(32),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFF7B61FF).withValues(alpha: 0.35),
                        blurRadius: 30,
                        offset: const Offset(0, 14),
                      ),
                    ],
                  ),
                  child: Column(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(3),
                        decoration: const BoxDecoration(
                          color: Colors.white,
                          shape: BoxShape.circle,
                        ),
                        child: GradientAvatar(
                          name: identity.displayName,
                          seed: identity.nodeId,
                          size: 72,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        identity.displayName,
                        style: theme.textTheme.headlineSmall
                            ?.copyWith(color: Colors.white),
                      ),
                      const SizedBox(height: 20),
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(24),
                        ),
                        child: QrImageView(
                          data: cardData,
                          // Shrinks on narrow phones (page, card and frame padding).
                          size: (MediaQuery.sizeOf(context).width - 120).clamp(160.0, 220.0),
                          eyeStyle: const QrEyeStyle(
                            eyeShape: QrEyeShape.circle,
                            color: Color(0xFF3B2FA8),
                          ),
                          dataModuleStyle: const QrDataModuleStyle(
                            dataModuleShape: QrDataModuleShape.circle,
                            color: Color(0xFF2A2350),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'SAFETY NUMBER',
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.75),
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.4,
                        ),
                      ),
                      const SizedBox(height: 4),
                      SelectableText(
                        identity.fingerprint,
                        style: const TextStyle(
                          color: Colors.white,
                          fontFamily: 'monospace',
                          fontSize: 17,
                          letterSpacing: 2,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                Text(
                  'Show this to a friend and let them scan it in person. '
                  'Their app will mark you as verified ✓',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(color: palette.subtle),
                ),
                const SizedBox(height: 24),
                for (final t in extraTiles) ...[t, const SizedBox(height: 10)],
                ListTile(
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                  tileColor: theme.colorScheme.surfaceContainerLow,
                  leading: const Icon(Icons.favorite_rounded, color: AppPalette.accent),
                  title: const Text('Open-source licenses'),
                  subtitle: const Text('Fluent Emoji · Blobmoji · Plus Jakarta Sans'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => showLicensePage(
                    context: context,
                    applicationName: 'Mesh Chat',
                    applicationLegalese:
                        'Stickers: Microsoft Fluent Emoji (MIT), Blobmoji (Apache 2.0). '
                        'Font: Plus Jakarta Sans (SIL OFL 1.1).',
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
