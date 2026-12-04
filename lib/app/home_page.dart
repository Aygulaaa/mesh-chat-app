import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../core/lifecycle/app_visibility.dart';
import '../core/notifications/notification_service.dart';
import '../core/ui/theme/app_theme.dart';
import '../core/ui/widgets/common.dart';
import '../core/usecase/usecase.dart';
import '../features/ai/presentation/cubit/ai_settings_cubit.dart';
import '../features/ai/presentation/widgets/assistant_mark.dart';
import '../features/chat/domain/entities/chat_message.dart';
import '../features/chat/presentation/cubit/chat_cubit.dart';
import '../features/chat/presentation/cubit/chat_list_cubit.dart';
import '../features/chat/data/transfer/transfer_stats.dart';
import '../features/chat/presentation/pages/chat_page.dart';
import '../features/chat/presentation/pages/transfer_stats_page.dart';
import '../features/chat/presentation/widgets/message_bubble.dart';
import '../features/contacts/domain/entities/contact.dart';
import '../features/contacts/domain/usecases/contact_usecases.dart';
import '../features/contacts/presentation/cubit/contacts_cubit.dart';
import '../features/contacts/presentation/pages/scan_qr_page.dart';
import '../features/identity/domain/entities/user_identity.dart';
import '../features/identity/domain/usecases/identity_usecases.dart';
import '../features/identity/presentation/pages/my_qr_page.dart';
import '../features/mesh/presentation/cubit/mesh_cubit.dart';
import '../features/mesh/presentation/widgets/mesh_status_card.dart';
import 'ai_bridge.dart';
import 'di/injection_container.dart';

/// Main screen. It lives in the `app` layer because it *composes* several
/// features (contacts, chat, mesh, identity); features never import each
/// other's pages.
class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.identity});
  final UserIdentity identity;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  StreamSubscription<String>? _notificationTaps;

  @override
  void initState() {
    super.initState();
    final notifications = sl<NotificationService>();
    _notificationTaps = notifications.taps.listen(_openChatById);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      // The app was opened by tapping a message notification.
      final launch = notifications.takeLaunchContactId();
      if (launch != null) unawaited(_openChatById(launch));
      // Join the mesh as soon as the user is in, then ask for notification
      // permission (one system dialog after the other, not on top).
      await context.read<MeshCubit>().start();
      await notifications.requestPermission();
    });
  }

  @override
  void dispose() {
    _notificationTaps?.cancel();
    super.dispose();
  }

  /// Opens a chat from a notification tap, unless it is already on screen.
  Future<void> _openChatById(String contactId) async {
    if (sl<AppVisibility>().openChatId == contactId) return;
    final contact = (await sl<GetContact>()(contactId)).valueOrNull;
    if (contact == null || !mounted) return;
    _openChat(contact);
  }

  Future<void> _openMyQr() async {
    final card = await sl<GetContactCard>()(const NoParams());
    if (!mounted) return;
    final data = card.valueOrNull;
    if (data == null) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (ctx) => MyQrPage(
        identity: widget.identity,
        cardData: data,
        extraTiles: [
          ListTile(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            tileColor: Theme.of(ctx).colorScheme.surfaceContainerLow,
            leading: const AssistantMark(size: 34, flat: true),
            title: const Text('Assistant'),
            subtitle: const Text('Offline answers, first-aid guide, nearby phones'),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => AiBridge.openSettings(ctx),
          ),
        ],
      ),
    ));
  }

  Future<void> _openScanner() async {
    final contacts = context.read<ContactsCubit>();
    final messenger = ScaffoldMessenger.of(context);
    final ok = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => ScanQrPage(
        onScanned: (raw) async {
          final r = await contacts.addFromQr(raw);
          return r.failureOrNull?.message;
        },
      ),
    ));
    if (ok == true) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Contact verified ✓')),
      );
    }
  }

  void _openChat(Contact contact) {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => BlocProvider(
        create: (_) => sl<ChatCubit>(param1: contact.id),
        child: ChatPage(
          onVerify: _openScanner,
          // Render nothing unless AI is on and a local model is installed.
          appBarAction: AiBridge.catchUpAction,
          composerAccessory: AiBridge.smartReplies,
        ),
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final neighbors = context.select<MeshCubit, Set<String>>(
      (m) => m.state.status.neighborIds.toSet(),
    );
    final summaries = context.watch<ChatListCubit>().state;
    final contactsState = context.watch<ContactsCubit>().state;

    // Conversations first (newest on top), then everyone else.
    final contacts = [...contactsState.contacts]..sort((a, b) {
        final ta = summaries[a.id]?.lastMessage.timestamp ?? a.lastSeen;
        final tb = summaries[b.id]?.lastMessage.timestamp ?? b.lastSeen;
        if (ta == null && tb == null) return a.displayName.compareTo(b.displayName);
        if (ta == null) return 1;
        if (tb == null) return -1;
        return tb.compareTo(ta);
      });
    final nearby = contacts.where((c) => neighbors.contains(c.id)).toList();

    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _openScanner,
        icon: const Icon(Icons.qr_code_scanner_rounded),
        label: const Text('Add friend'),
      ),
      body: CustomScrollView(
        slivers: [
          SliverAppBar.large(
            title: const Text('Chats'),
            actions: [
              // Only visible once the user switched AI on.
              BlocBuilder<AiSettingsCubit, AiSettingsState>(
                buildWhen: (a, b) => a.enabled != b.enabled,
                builder: (context, ai) => ai.enabled
                    ? IconButton(
                        tooltip: 'Assistant',
                        icon: const AssistantGlyph(size: 26),
                        onPressed: () => context.read<AiSettingsCubit>().state.assistantAvailable
                            ? AiBridge.openAssistant(context)
                            : AiBridge.openSettings(context),
                      )
                    : const SizedBox.shrink(),
              ),
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: GestureDetector(
                  onTap: _openMyQr,
                  child: Tooltip(
                    message: 'My QR code',
                    child: GradientAvatar(
                      name: widget.identity.displayName,
                      seed: widget.identity.nodeId,
                      size: 38,
                    ),
                  ),
                ),
              ),
            ],
          ),
          SliverToBoxAdapter(
            child: MeshStatusCard(
              onTap: () => Navigator.of(context).push(TransferStatsPage.route(sl<TransferStatsLog>())),
            ),
          ),
          if (nearby.isNotEmpty)
            SliverToBoxAdapter(
              child: _NearbyStrip(contacts: nearby, onTap: _openChat),
            ),
          if (contactsState.loading)
            const SliverFillRemaining(
              child: Center(child: CircularProgressIndicator()),
            )
          else if (contacts.isEmpty)
            const SliverFillRemaining(hasScrollBody: false, child: _EmptyHome())
          else
            SliverPadding(
              padding: const EdgeInsets.only(bottom: 96),
              sliver: SliverList.builder(
                itemCount: contacts.length,
                itemBuilder: (_, i) {
                  final c = contacts[i];
                  return _ConversationTile(
                    contact: c,
                    summary: summaries[c.id],
                    isNeighbor: neighbors.contains(c.id),
                    onTap: () => _openChat(c),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

/// "Nearby now" row, like stories: people directly in Bluetooth range.
class _NearbyStrip extends StatelessWidget {
  const _NearbyStrip({required this.contacts, required this.onTap});
  final List<Contact> contacts;
  final ValueChanged<Contact> onTap;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 6),
          child: Text(
            'NEARBY NOW',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.2,
              color: context.palette.subtle,
            ),
          ),
        ),
        SizedBox(
          // Avatar + one line of name, which grows with the text size.
          height: 70 + MediaQuery.textScalerOf(context).scale(22),
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: contacts.length,
            separatorBuilder: (_, _) => const SizedBox(width: 14),
            itemBuilder: (_, i) {
              final c = contacts[i];
              return GestureDetector(
                onTap: () => onTap(c),
                child: SizedBox(
                  width: 64,
                  child: Column(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(2.5),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: context.palette.brandGradient,
                        ),
                        child: Container(
                          padding: const EdgeInsets.all(2),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: Theme.of(context).colorScheme.surface,
                          ),
                          child: GradientAvatar(name: c.displayName, seed: c.id, size: 52),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        c.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _ConversationTile extends StatelessWidget {
  const _ConversationTile({
    required this.contact,
    required this.summary,
    required this.isNeighbor,
    required this.onTap,
  });

  final Contact contact;
  final ConversationSummary? summary;
  final bool isNeighbor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = context.palette;
    final last = summary?.lastMessage;
    final unread = summary?.unreadCount ?? 0;

    final preview = last?.preview ??
        (isNeighbor ? 'Nearby — say hi 👋' : 'Tap to start an encrypted chat');

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          children: [
            GradientAvatar(
              name: contact.displayName,
              seed: contact.id,
              size: 54,
              online: isNeighbor,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          contact.displayName,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium,
                        ),
                      ),
                      if (contact.isVerified) ...[
                        const SizedBox(width: 4),
                        Icon(Icons.verified_rounded, size: 16, color: theme.colorScheme.primary),
                      ],
                      const Spacer(),
                      if (last != null)
                        Text(
                          formatListTime(last.timestamp),
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: unread > 0 ? FontWeight.w800 : FontWeight.w500,
                            color: unread > 0 ? theme.colorScheme.primary : palette.subtle,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      if (last != null && last.isOutgoing) ...[
                        StatusTicks(
                          status: last.status,
                          color: palette.subtle,
                          readColor: palette.online,
                        ),
                        const SizedBox(width: 4),
                      ],
                      Expanded(
                        child: Text(
                          preview,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            color: unread > 0 ? theme.colorScheme.onSurface : palette.subtle,
                            fontWeight: unread > 0 ? FontWeight.w600 : FontWeight.w400,
                          ),
                        ),
                      ),
                      if (unread > 0)
                        Container(
                          margin: const EdgeInsets.only(left: 8),
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                          constraints: const BoxConstraints(minWidth: 22),
                          decoration: BoxDecoration(
                            gradient: palette.brandGradient,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            unread > 99 ? '99+' : '$unread',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                    ],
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

class _EmptyHome extends StatelessWidget {
  const _EmptyHome();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 24, 32, 120),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Transform.rotate(
                angle: -0.2,
                child: Image.asset('assets/stickers/animals/panda.png', width: 72),
              ),
              Image.asset('assets/stickers/animals/rabbit_face.png', width: 92),
              Transform.rotate(
                angle: 0.2,
                child: Image.asset('assets/stickers/animals/cat_face.png', width: 72),
              ),
            ],
          ),
          const SizedBox(height: 20),
          Text('No one here yet', style: theme.textTheme.headlineSmall),
          const SizedBox(height: 8),
          Text(
            'Friends running Mesh Chat nearby appear automatically. '
            'Scan their QR code to add and verify them.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(color: context.palette.subtle),
          ),
        ],
      ),
    );
  }
}
