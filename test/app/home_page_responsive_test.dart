import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mesh_chat_app/app/di/injection_container.dart';
import 'package:mesh_chat_app/app/home_page.dart';
import 'package:mesh_chat_app/core/notifications/notification_service.dart';
import 'package:mesh_chat_app/core/ui/theme/app_theme.dart';
import 'package:mesh_chat_app/features/ai/presentation/cubit/ai_settings_cubit.dart';
import 'package:mesh_chat_app/features/chat/data/transfer/transfer_stats.dart';
import 'package:mesh_chat_app/features/chat/domain/entities/chat_message.dart';
import 'package:mesh_chat_app/features/chat/presentation/cubit/chat_list_cubit.dart';
import 'package:mesh_chat_app/features/chat/presentation/pages/transfer_stats_page.dart';
import 'package:mesh_chat_app/features/contacts/domain/entities/contact.dart';
import 'package:mesh_chat_app/features/contacts/presentation/cubit/contacts_cubit.dart';
import 'package:mesh_chat_app/features/identity/domain/entities/user_identity.dart';
import 'package:mesh_chat_app/features/mesh/domain/entities/mesh_status.dart';
import 'package:mesh_chat_app/features/mesh/presentation/cubit/mesh_cubit.dart';

/// The home screen (chat list, nearby strip, mesh card) and the transfer
/// speed page on the same sizes and text scales as the chat screens.

class _Mesh extends Cubit<MeshViewState> implements MeshCubit {
  _Mesh(super.initial);
  @override
  Future<void> start() async {}
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _ChatList extends Cubit<Map<String, ConversationSummary>> implements ChatListCubit {
  _ChatList(super.initial);
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Contacts extends Cubit<ContactsState> implements ContactsCubit {
  _Contacts(super.initial);
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Ai extends Cubit<AiSettingsState> implements AiSettingsCubit {
  _Ai() : super(const AiSettingsState());
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Notifications implements NotificationService {
  @override
  Stream<String> get taps => const Stream.empty();
  @override
  String? takeLaunchContactId() => null;
  @override
  Future<bool> requestPermission() async => true;
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

/// In memory: widget tests cannot wait on real file IO.
class _MemLog extends TransferStatsLog {
  _MemLog(this.items) : super(File('unused'));
  final List<TransferStat> items;
  @override
  Future<List<TransferStat>> recent() async => items;
}

final _now = DateTime(2026, 12, 4, 14, 5);

Contact _contact(int i, String name) => Contact(
  id: '00112233445566${i.toString().padLeft(2, '0')}',
  publicKey: Uint8List(32),
  displayName: name,
  isVerified: i.isEven,
  lastSeen: _now.subtract(Duration(hours: i)),
);

final _contacts = [
  _contact(1, 'Alexandra Konstantinopolskaya-Vereshchagina'),
  _contact(2, 'Bob'),
  _contact(3, 'Gülnara Atayewa'),
  _contact(4, 'Dmitry'),
  _contact(5, 'Emre'),
  _contact(6, 'Merdan'),
];

ChatMessage _last(Contact c, String text, {AttachmentKind? kind}) => ChatMessage(
  id: 'm${c.id}',
  contactId: c.id,
  text: text,
  isOutgoing: c.id.endsWith('2'),
  timestamp: _now,
  status: MessageStatus.delivered,
  kind: kind == null ? MessageKind.text : MessageKind.attachment,
  attachment: kind == null
      ? null
      : Attachment(
          transferId: 't${c.id}',
          kind: kind,
          mime: '',
          fileName: 'a_very_long_file_name_from_the_meeting_final_v3.pdf',
          sizeBytes: 1000,
          status: AttachmentStatus.complete,
          progress: 1,
        ),
);

final _summaries = {
  _contacts[0].id: ConversationSummary(
    contactId: _contacts[0].id,
    lastMessage: _last(_contacts[0], 'Are you near the library? I can relay through you if you keep the app open.'),
    unreadCount: 128,
  ),
  _contacts[1].id: ConversationSummary(
    contactId: _contacts[1].id,
    lastMessage: _last(_contacts[1], '', kind: AttachmentKind.file),
    unreadCount: 0,
  ),
  _contacts[2].id: ConversationSummary(
    contactId: _contacts[2].id,
    lastMessage: _last(_contacts[2], '', kind: AttachmentKind.video),
    unreadCount: 3,
  ),
};

const _sizes = {
  'small 320×568': Size(320, 568),
  'phone 360×640': Size(360, 640),
  'landscape 640×360': Size(640, 360),
  'tablet 800×1280': Size(800, 1280),
};

Future<void> _pump(
  WidgetTester tester,
  Widget page,
  Size size,
  double scale, {
  ContactsState contacts = const ContactsState(contacts: [], loading: false),
}) async {
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = size * 2;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MultiBlocProvider(
      providers: [
        BlocProvider<MeshCubit>.value(
          value: _Mesh(
            MeshViewState(
              status: MeshStatus(
                state: MeshState.running,
                neighborIds: [for (final c in _contacts.take(5)) c.id],
                bufferedPackets: 1234,
              ),
            ),
          ),
        ),
        BlocProvider<ChatListCubit>.value(value: _ChatList(_summaries)),
        BlocProvider<ContactsCubit>.value(value: _Contacts(contacts)),
        BlocProvider<AiSettingsCubit>.value(value: _Ai()),
      ],
      child: MaterialApp(
        theme: AppTheme.light(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: page,
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 50));
  await tester.pump(const Duration(milliseconds: 400));
}

void _noOverflow(WidgetTester tester) {
  final e = tester.takeException();
  if (e != null) fail(e is FlutterError ? e.toStringDeep() : '$e');
}

final _identity = UserIdentity(nodeId: 'ffeeddccbbaa9988', displayName: 'Aygul', publicKey: Uint8List(32));

void main() {
  setUp(() => sl.registerSingleton<NotificationService>(_Notifications()));
  tearDown(sl.reset);

  for (final size in _sizes.entries) {
    for (final scale in [1.0, 1.4]) {
      final tag = '${size.key}, text ×$scale';

      testWidgets('home with conversations and nearby phones — $tag', (tester) async {
        await _pump(
          tester,
          HomePage(identity: _identity),
          size.value,
          scale,
          contacts: ContactsState(contacts: _contacts, loading: false),
        );
        _noOverflow(tester);
        expect(find.text('Bob'), findsWidgets);
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
      });

      testWidgets('home with no friends yet — $tag', (tester) async {
        await _pump(tester, HomePage(identity: _identity), size.value, scale);
        _noOverflow(tester);
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
      });

      testWidgets('transfer speed page — $tag', (tester) async {
        final stats = [
          for (var i = 0; i < 6; i++)
            TransferStat(
              outgoing: i.isOdd,
              kind: ['image', 'video', 'audio'][i % 3],
              bytes: 1024 * 1024 * (i + 1),
              chunks: 512,
              elapsedMs: 60000 + i * 10000,
              hops: i.isOdd ? -1 : i ~/ 2,
              requests: 12,
              extraChunks: 3,
              finishedAt: _now,
            ),
        ];
        await _pump(tester, TransferStatsPage(log: _MemLog(stats)), size.value, scale);
        _noOverflow(tester);
        expect(find.text('Median by path'), findsOneWidget);
        await _pump(tester, TransferStatsPage(log: _MemLog(const [])), size.value, scale);
        _noOverflow(tester);
      });
    }
  }
}
