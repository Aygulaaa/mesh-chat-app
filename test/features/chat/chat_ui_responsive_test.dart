import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mesh_chat_app/core/ui/theme/app_theme.dart';
import 'package:mesh_chat_app/features/chat/domain/entities/chat_message.dart';
import 'package:mesh_chat_app/features/chat/presentation/cubit/chat_cubit.dart';
import 'package:mesh_chat_app/features/chat/presentation/pages/chat_page.dart';
import 'package:mesh_chat_app/features/contacts/domain/entities/contact.dart';
import 'package:mesh_chat_app/features/identity/domain/entities/user_identity.dart';
import 'package:mesh_chat_app/features/identity/presentation/pages/my_qr_page.dart';
import 'package:mesh_chat_app/features/identity/presentation/pages/onboarding_page.dart';
import 'package:mesh_chat_app/features/mesh/domain/entities/mesh_status.dart';
import 'package:mesh_chat_app/features/mesh/presentation/cubit/mesh_cubit.dart';
import 'package:mesh_chat_app/features/mesh/presentation/widgets/mesh_status_card.dart';
import 'package:mesh_chat_app/features/stickers/presentation/cubit/stickers_cubit.dart';

/// Renders the chat screens on a small phone, a normal phone, a phone in
/// landscape and a tablet, with normal and large text, and fails on any
/// "RenderFlex overflowed" error.

// ------------------------------------------------------------------- fakes

class _Chat extends Cubit<ChatState> implements ChatCubit {
  _Chat(super.initial);
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Mesh extends Cubit<MeshViewState> implements MeshCubit {
  _Mesh(super.initial);
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Stickers extends Cubit<StickersState> implements StickersCubit {
  _Stickers() : super(const StickersState());
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

// -------------------------------------------------------------------- data

final _contact = Contact(
  id: '0011223344556677',
  publicKey: Uint8List(32),
  displayName: 'Alexandra Konstantinopolskaya',
  isVerified: false,
);

final _now = DateTime(2026, 12, 2, 14, 5);

ChatMessage _msg(String id, {bool mine = false, String text = '', Attachment? attachment}) => ChatMessage(
  id: id,
  contactId: _contact.id,
  text: text,
  isOutgoing: mine,
  timestamp: _now,
  status: mine ? MessageStatus.delivered : MessageStatus.received,
  kind: attachment == null ? MessageKind.text : MessageKind.attachment,
  attachment: attachment,
);

Attachment _att(
  AttachmentKind kind, {
  String name = 'file.bin',
  AttachmentStatus status = AttachmentStatus.receiving,
  double progress = 0.4,
  int width = 1600,
  int height = 1200,
}) => Attachment(
  transferId: '$kind$name',
  kind: kind,
  mime: 'application/octet-stream',
  fileName: name,
  sizeBytes: 3 * 1024 * 1024,
  status: status,
  progress: progress,
  durationMs: 42000,
  width: width,
  height: height,
);

final _messages = [
  _msg('1', text: 'Hi! Are you near the library? I can relay through you.'),
  _msg('2', mine: true, text: 'Yes, second floor.'),
  _msg('3', attachment: _att(AttachmentKind.image)),
  _msg('4', mine: true, text: 'Look at this', attachment: _att(AttachmentKind.image, width: 900, height: 1600)),
  _msg('5', attachment: _att(AttachmentKind.video)),
  _msg('6', mine: true, attachment: _att(AttachmentKind.audio, status: AttachmentStatus.complete, progress: 1)),
  _msg('7', attachment: _att(AttachmentKind.audio)),
  _msg('8', attachment: _att(AttachmentKind.file, name: 'very_long_document_name_for_the_meeting_2026_final_v3.pdf')),
  _msg(
    '9',
    mine: true,
    attachment: _att(AttachmentKind.file, name: 'notes.txt', status: AttachmentStatus.complete, progress: 1),
  ),
];

// ------------------------------------------------------------------- setup

/// Logical sizes. Physical size = logical × 2.
const _sizes = {
  'small 320×568': Size(320, 568),
  'phone 360×640': Size(360, 640),
  'landscape 640×360': Size(640, 360),
  'tablet 800×1280': Size(800, 1280),
};

const _textScales = [1.0, 1.4];

Future<void> _pump(
  WidgetTester tester,
  Widget page, {
  required Size size,
  required double textScale,
  ChatState chat = const ChatState(),
  double keyboard = 0,
}) async {
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = size * 2;
  tester.view.viewInsets = FakeViewPadding(bottom: keyboard * 2);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MultiBlocProvider(
      providers: [
        BlocProvider<ChatCubit>.value(value: _Chat(chat)),
        BlocProvider<MeshCubit>.value(
          value: _Mesh(
            MeshViewState(
              status: MeshStatus(state: MeshState.running, neighborIds: [_contact.id], bufferedPackets: 12),
            ),
          ),
        ),
        BlocProvider<StickersCubit>.value(value: _Stickers()),
      ],
      child: MaterialApp(
        theme: AppTheme.light(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: page,
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 50));
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.tap(f);
  await tester.pump(const Duration(milliseconds: 50));
  await tester.pump(const Duration(milliseconds: 400));
}

/// Removes the widget tree so periodic timers (recording clock, radar)
/// are cancelled before the test ends.
Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump();
}

/// Fails with the full report (which widget, by how much) on any overflow.
void _noOverflow(WidgetTester tester) {
  final e = tester.takeException();
  if (e != null) fail(e is FlutterError ? e.toStringDeep() : '$e');
}

Widget _chatPage() => ChatPage(onVerify: () {});

void main() {
  for (final size in _sizes.entries) {
    for (final scale in _textScales) {
      final tag = '${size.key}, text ×$scale';

      testWidgets('chat with every kind of message — $tag', (tester) async {
        await _pump(
          tester,
          _chatPage(),
          size: size.value,
          textScale: scale,
          chat: ChatState(
            contact: _contact,
            messages: _messages,
            busyLabel: 'Preparing video…',
            pending: [
              for (final k in [AttachmentKind.image, AttachmentKind.video, AttachmentKind.file])
                _msg(
                  'p$k',
                  mine: true,
                  attachment: _att(
                    k,
                    name: 'IMG_20261204_very_long_camera_name.jpg',
                    status: AttachmentStatus.uploading,
                    progress: 0,
                  ),
                ),
            ],
          ),
        );
        _noOverflow(tester);
        await _unmount(tester);
      });

      testWidgets('empty chat with the keyboard open — $tag', (tester) async {
        await _pump(
          tester,
          _chatPage(),
          size: size.value,
          textScale: scale,
          keyboard: size.value.height * 0.42,
          chat: ChatState(contact: _contact),
        );
        _noOverflow(tester);
        await _unmount(tester);
      });

      testWidgets('sticker panel, attach sheet and safety sheet — $tag', (tester) async {
        await _pump(
          tester,
          _chatPage(),
          size: size.value,
          textScale: scale,
          chat: ChatState(contact: _contact, messages: _messages),
        );
        await _tap(tester, find.byTooltip('Stickers'));
        _noOverflow(tester);
        await _tap(tester, find.byTooltip('Keyboard'));
        await _tap(tester, find.byTooltip('Attach'));
        _noOverflow(tester);
        await tester.tapAt(const Offset(5, 5)); // close the sheet
        await tester.pump(const Duration(milliseconds: 400));
        await _tap(tester, find.byTooltip('Safety number'));
        _noOverflow(tester);
        await _unmount(tester);
      });

      testWidgets('recording a voice note — $tag', (tester) async {
        await _pump(
          tester,
          _chatPage(),
          size: size.value,
          textScale: scale,
          chat: ChatState(contact: _contact, recordingSince: _now, level: 0.6),
        );
        _noOverflow(tester);
        await _unmount(tester);
      });

      testWidgets('home status card, profile and onboarding — $tag', (tester) async {
        await _pump(
          tester,
          const Scaffold(body: SafeArea(child: MeshStatusCard())),
          size: size.value,
          textScale: scale,
        );
        _noOverflow(tester);
        await _pump(
          tester,
          MyQrPage(
            identity: UserIdentity(nodeId: _contact.id, displayName: _contact.displayName, publicKey: Uint8List(32)),
            cardData: 'meshchat://contact/${'A' * 120}',
          ),
          size: size.value,
          textScale: scale,
        );
        _noOverflow(tester);
        await _pump(tester, const OnboardingPage(), size: size.value, textScale: scale);
        _noOverflow(tester);
        await _unmount(tester);
      });
    }
  }
}
