import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../../../../core/constants/mesh_constants.dart';
import '../../../../core/error/failures.dart';
import '../../../../core/mesh/protocol/mesh_packet.dart';
import '../../../../core/mesh/protocol/message_content.dart';
import '../../../../core/mesh/protocol/packet_payloads.dart';
import '../../../../core/storage/media_store.dart';
import '../../../../core/utils/bytes.dart';
import '../../../../core/utils/result.dart';
import '../../../../core/utils/serial_queue.dart';
import '../../../contacts/domain/entities/contact.dart';
import '../../../contacts/domain/repositories/contact_repository.dart';
import '../../domain/entities/chat_message.dart';
import '../../domain/repositories/chat_repository.dart';
import '../datasources/attachment_local_data_source.dart';
import '../datasources/chat_mesh_data_source.dart';
import '../datasources/message_local_data_source.dart';
import '../media/media_processor.dart';
import '../models/attachment_record.dart';
import '../transfer/file_transfer_manager.dart';

/// Orchestrates sending, receiving, receipts, retries and file transfers.
///
/// Reliability model (end-to-end, like TCP but over a flaky mesh):
///  1. A message is saved locally *before* it is sent, so it survives app
///     restarts and "no one in range".
///  2. It is retransmitted (same id, same ciphertext) whenever a new
///     neighbour appears and periodically with exponential backoff.
///  3. The recipient answers with an encrypted ACK; duplicates are ignored
///     by id. For attachments the ACK is only sent once the whole file
///     arrived and its SHA-256 matched (see [FileTransferManager]).
///  4. When the recipient actually *sees* the message, it sends an encrypted
///     read receipt (one packet for many messages). Receipts sit in their
///     own outbox and are retried until the sender ACKs them, so "read"
///     ticks are as reliable as "delivered" ticks.
class ChatRepositoryImpl implements ChatRepository {
  ChatRepositoryImpl({
    required MessageLocalDataSource local,
    required AttachmentLocalDataSource attachments,
    required ChatMeshDataSource remote,
    required ContactRepository contacts,
    required FileTransferManager transfers,
    required MediaProcessor media,
    required MediaStore store,
  })  : _local = local,
        _attachments = attachments,
        _remote = remote,
        _contacts = contacts,
        _transfers = transfers,
        _media = media,
        _store = store {
    _transfers.onIncomingComplete = _ackCompletedTransfer;
    _subs
      ..add(_remote.incoming.listen(_onIncoming))
      ..add(_remote.neighborJoined.listen((_) {
        _retryOutbox(force: true);
        _transfers.onNeighborJoined();
      }));
    _timer = Timer.periodic(
      MeshConstants.outboxRetryInterval,
      (_) => _retryOutbox(),
    );
    unawaited(_resumeReceipts());
  }

  final MessageLocalDataSource _local;
  final AttachmentLocalDataSource _attachments;
  final ChatMeshDataSource _remote;
  final ContactRepository _contacts;
  final FileTransferManager _transfers;
  final MediaProcessor _media;
  final MediaStore _store;
  final List<StreamSubscription<dynamic>> _subs = [];
  late final Timer _timer;

  /// Per-message retry backoff (in memory; resets on app restart).
  final Map<String, ({int attempts, DateTime nextAt})> _backoff = {};
  bool _retrying = false;
  DateTime _lastExpiry = DateTime.fromMillisecondsSinceEpoch(0);

  final _incoming = StreamController<ChatMessage>.broadcast();

  /// Receipts are built one contact at a time, never concurrently (two
  /// builds could otherwise pick the same messages).
  final SerialQueue _receiptQueue = SerialQueue();

  /// Messages arriving in a burst while the chat is open are acknowledged
  /// as read in one receipt instead of one each.
  final Map<String, Timer> _receiptDebounce = {};
  static const _receiptDelay = Duration(milliseconds: 1200);

  /// A receipt older than this is rebuilt: relays drop packets older than
  /// [MeshConstants.packetMaxAge].
  static final _receiptMaxAge =
      MeshConstants.packetMaxAge - const Duration(hours: 1);

  /// When we last ACKed each incoming message (insertion ordered).
  final Map<String, DateTime> _lastAckAt = {};
  static const _reAckInterval = Duration(seconds: 5);

  Future<void> dispose() async {
    _timer.cancel();
    for (final t in _receiptDebounce.values) {
      t.cancel();
    }
    await _incoming.close();
    _transfers.dispose();
    for (final s in _subs) {
      await s.cancel();
    }
  }

  // ===========================================================================
  // Queries
  // ===========================================================================

  @override
  Stream<List<ChatMessage>> watchConversation(String contactId) =>
      _local.watchConversation(contactId);

  @override
  Stream<List<ConversationSummary>> watchSummaries() => _local.watchSummaries();

  @override
  Stream<ChatMessage> watchIncoming() => _incoming.stream;

  @override
  Future<Result<void>> markConversationRead(String contactId) async {
    try {
      if (await _local.markRead(contactId)) _scheduleReceipts(contactId);
      return const Result.ok(null);
    } catch (e) {
      return Result.err(StorageFailure('$e'));
    }
  }

  // ===========================================================================
  // Sending
  // ===========================================================================

  @override
  Future<Result<ChatMessage>> sendText({
    required String contactId,
    required String text,
  }) =>
      _sendContent(
        contactId: contactId,
        content: TextContent(text),
        build: (id, ts) => ChatMessage(
          id: id,
          contactId: contactId,
          text: text,
          isOutgoing: true,
          timestamp: ts,
          status: MessageStatus.queued,
        ),
      );

  @override
  Future<Result<ChatMessage>> sendSticker({
    required String contactId,
    required StickerRef sticker,
  }) =>
      _sendContent(
        contactId: contactId,
        content: StickerContent(
          packId: sticker.packId,
          stickerId: sticker.stickerId,
          emoji: sticker.emoji,
        ),
        build: (id, ts) => ChatMessage(
          id: id,
          contactId: contactId,
          text: '',
          isOutgoing: true,
          timestamp: ts,
          status: MessageStatus.queued,
          kind: MessageKind.sticker,
          sticker: sticker,
        ),
      );

  @override
  Future<Result<ChatMessage>> sendAttachment({
    required String contactId,
    required AttachmentDraft draft,
  }) async {
    final contact = (await _contacts.getContact(contactId)).valueOrNull;
    if (contact == null) {
      return Result.err(NotFoundFailure('Unknown contact $contactId'));
    }
    final transferId = bytesToHex(randomBytes(16));
    try {
      final prepared = await _media.prepare(draft, transferId);
      final sha = await _store.sha256OfFile(prepared.path);
      final chunkCount =
          (prepared.sizeBytes / MeshConstants.chunkSize).ceil();
      final manifest = AttachmentManifest(
        kind: FileTransferManager.wireKindOf(prepared.kind),
        transferId: hexToBytes(transferId),
        sizeBytes: prepared.sizeBytes,
        chunkSize: MeshConstants.chunkSize,
        chunkCount: chunkCount,
        sha256: sha,
        mime: prepared.mime,
        fileName: prepared.fileName,
        durationMs: prepared.durationMs,
        width: prepared.width,
        height: prepared.height,
        thumbnail: prepared.thumbnail,
        waveform: prepared.waveform,
        caption: draft.caption,
      );
      final packet = await _remote.buildMessage(
        recipientIdHex: contact.id,
        recipientPublicKey: contact.publicKey,
        content: manifest,
      );
      final record = AttachmentRecord(
        transferId: transferId,
        messageId: packet.packetIdHex,
        contactId: contact.id,
        outgoing: true,
        kind: prepared.kind,
        mime: prepared.mime,
        fileName: prepared.fileName,
        size: prepared.sizeBytes,
        chunkSize: MeshConstants.chunkSize,
        chunkCount: chunkCount,
        sha256: sha,
        localPath: prepared.path,
        status: AttachmentStatus.uploading,
        createdAt: DateTime.now(),
        durationMs: prepared.durationMs,
        width: prepared.width,
        height: prepared.height,
        thumbnail: prepared.poster ?? prepared.thumbnail,
        waveform: prepared.waveform,
      );
      await _attachments.insert(record);

      final message = ChatMessage(
        id: packet.packetIdHex,
        contactId: contact.id,
        text: draft.caption,
        isOutgoing: true,
        timestamp: DateTime.fromMillisecondsSinceEpoch(packet.timestampMs),
        status: MessageStatus.queued,
        kind: MessageKind.attachment,
        attachment: record.toEntity(),
      );
      await _local.insertOutgoing(message, packet.encode(),
          transferId: transferId);
      _scheduleBackoff(message.id, attempts: 0);

      if (await _remote.send(packet) > 0) await _local.markSent(message.id);
      _transfers.startOutgoing(record);
      return Result.ok(message);
    } on MediaTooLargeException catch (e) {
      return Result.err(ValidationFailure(e.toString()));
    } on FormatException catch (e) {
      return Result.err(ValidationFailure('Unsupported file: ${e.message}'));
    } catch (e) {
      return Result.err(StorageFailure('Could not send file: $e'));
    }
  }

  Future<Result<ChatMessage>> _sendContent({
    required String contactId,
    required MessageContent content,
    required ChatMessage Function(String id, DateTime ts) build,
  }) async {
    final contact = (await _contacts.getContact(contactId)).valueOrNull;
    if (contact == null) {
      return Result.err(NotFoundFailure('Unknown contact $contactId'));
    }
    try {
      final packet = await _remote.buildMessage(
        recipientIdHex: contact.id,
        recipientPublicKey: contact.publicKey,
        content: content,
      );
      var message = build(
        packet.packetIdHex,
        DateTime.fromMillisecondsSinceEpoch(packet.timestampMs),
      );
      await _local.insertOutgoing(message, packet.encode());
      _scheduleBackoff(message.id, attempts: 0);
      if (await _remote.send(packet) > 0) {
        await _local.markSent(message.id);
        message = message.withStatus(MessageStatus.sent);
      }
      return Result.ok(message);
    } on ArgumentError catch (e) {
      return Result.err(CryptoFailure('Invalid contact key: ${e.message}'));
    } catch (e) {
      return Result.err(StorageFailure('Could not send: $e'));
    }
  }

  // ===========================================================================
  // Incoming
  // ===========================================================================

  Future<void> _onIncoming(MeshPacket packet) async {
    try {
      switch (packet.type) {
        case PacketType.message:
          await _onMessage(packet);
        case PacketType.ack:
          await _onAck(packet);
        case PacketType.chunk:
          await _transfers.onChunk(packet);
        case PacketType.chunkRequest:
          await _transfers.onChunkRequest(packet);
        case PacketType.read:
          await _onReadReceipt(packet);
        case PacketType.announce || PacketType.aiCaps || PacketType.ai:
          break; // not chat traffic (filtered out by the data source)
      }
    } catch (e, st) {
      debugPrint('[chat] failed to handle ${packet.type}: $e\n$st');
    }
  }

  Future<void> _onMessage(MeshPacket packet) async {
    final decrypted = await _remote.openMessage(packet);
    if (decrypted == null) return; // forged, corrupted or not for us

    // Trust on first use: remember the sender's key; refuse if it
    // contradicts a key we already pinned.
    final pinned = await _contacts.rememberPeer(
      id: packet.senderHex,
      publicKey: decrypted.senderPublicKey,
    );
    final contact = pinned.valueOrNull;
    if (contact == null) {
      debugPrint('[chat] rejected message: ${pinned.failureOrNull}');
      return;
    }

    final ts = DateTime.fromMillisecondsSinceEpoch(packet.timestampMs);
    final id = packet.packetIdHex;

    switch (decrypted.content) {
      case TextContent(:final text):
        await _storeIncoming(ChatMessage(
          id: id,
          contactId: contact.id,
          text: text,
          isOutgoing: false,
          timestamp: ts,
          status: MessageStatus.received,
          isRead: false,
        ));
        await _ack(id, contact);

      case StickerContent(:final packId, :final stickerId, :final emoji):
        await _storeIncoming(ChatMessage(
          id: id,
          contactId: contact.id,
          text: '',
          isOutgoing: false,
          timestamp: ts,
          status: MessageStatus.received,
          kind: MessageKind.sticker,
          sticker: StickerRef(
            packId: packId,
            stickerId: stickerId,
            emoji: emoji,
          ),
          isRead: false,
        ));
        await _ack(id, contact);

      case final AttachmentManifest m:
        final transferId = bytesToHex(m.transferId);
        await _storeIncoming(
          ChatMessage(
            id: id,
            contactId: contact.id,
            text: m.caption,
            isOutgoing: false,
            timestamp: ts,
            status: MessageStatus.received,
            kind: MessageKind.attachment,
            isRead: false,
            // Only used for the notification preview ("📷 Photo").
            attachment: Attachment(
              transferId: transferId,
              kind: FileTransferManager.kindOf(m.kind),
              mime: m.mime,
              fileName: m.fileName,
              sizeBytes: m.sizeBytes,
              status: AttachmentStatus.receiving,
              progress: 0,
            ),
          ),
          transferId: transferId,
        );
        final complete = await _transfers.onManifest(
          messageIdHex: id,
          senderIdHex: contact.id,
          senderPublicKey: contact.publicKey,
          manifest: m,
        );
        // Attachments are ACKed only once the whole file is here.
        if (complete) await _ack(id, contact);
    }
  }

  /// Saves a new incoming message and announces it (notifications).
  /// Retransmitted copies are stored once and announced once.
  Future<void> _storeIncoming(ChatMessage m, {String? transferId}) async {
    if (await _local.insertIncomingIfAbsent(m, transferId: transferId)) {
      _incoming.add(m);
    }
  }

  Future<void> _ackCompletedTransfer(AttachmentRecord rec) async {
    final contact = (await _contacts.getContact(rec.contactId)).valueOrNull;
    if (contact != null) await _ack(rec.messageId, contact, force: true);
    // The user may have looked at the bubble while the file was arriving;
    // its read receipt was held back until now.
    _scheduleReceipts(rec.contactId, immediately: true);
    // The manifest only carried a 56 px preview; show a real frame now.
    if (rec.kind == AttachmentKind.video) {
      final poster = await _media.posterOf(rec.localPath);
      if (poster != null) {
        await _attachments.saveThumbnail(rec.transferId, poster);
      }
    }
  }

  /// ACK duplicates too (the sender may have missed our last ACK), but at
  /// most once per few seconds — flooded copies arrive via several paths.
  Future<void> _ack(String messageId, Contact to, {bool force = false}) async {
    final now = DateTime.now();
    final last = _lastAckAt[messageId];
    if (!force && last != null && now.difference(last) < _reAckInterval) {
      return;
    }
    _lastAckAt[messageId] = now;
    if (_lastAckAt.length > 500) _lastAckAt.remove(_lastAckAt.keys.first);

    final ack = await _remote.buildAck(
      messageIdHex: messageId,
      recipientIdHex: to.id,
      recipientPublicKey: to.publicKey,
    );
    await _remote.send(ack);
  }

  Future<void> _onAck(MeshPacket packet) async {
    final contact = (await _contacts.getContact(packet.senderHex)).valueOrNull;
    if (contact == null) return;
    final ackedId = await _remote.openAck(packet, contact.publicKey);
    if (ackedId == null) return;
    _backoff.remove(ackedId);
    // Either one of our read receipts…
    if (await _local.confirmReceipt(ackedId, fromContactId: contact.id)) {
      return;
    }
    // …or one of our messages.
    if (await _local.markDelivered(ackedId, fromContactId: contact.id)) {
      await _transfers.onDelivered(ackedId);
    }
  }

  // ===========================================================================
  // Read receipts
  // ===========================================================================

  /// The contact read some of our messages.
  Future<void> _onReadReceipt(MeshPacket packet) async {
    final contact = (await _contacts.getContact(packet.senderHex)).valueOrNull;
    if (contact == null) return;
    final ids = await _remote.openReadReceipt(packet, contact.publicKey);
    if (ids == null) return;
    // Read implies delivered: stop retrying, finish file uploads whose
    // delivery ACK got lost.
    final newlyDelivered =
        await _local.markReadByPeer(ids, fromContactId: contact.id);
    for (final id in ids) {
      _backoff.remove(id);
    }
    for (final id in newlyDelivered) {
      await _transfers.onDelivered(id);
    }
    await _ack(packet.packetIdHex, contact);
  }

  void _scheduleReceipts(String contactId, {bool immediately = false}) {
    _receiptDebounce.remove(contactId)?.cancel();
    if (immediately) {
      unawaited(_flushReceipts(contactId));
      return;
    }
    _receiptDebounce[contactId] = Timer(_receiptDelay, () {
      _receiptDebounce.remove(contactId);
      unawaited(_flushReceipts(contactId));
    });
  }

  /// Builds, stores and sends receipts for every read-but-unreported
  /// message from [contactId].
  Future<void> _flushReceipts(String contactId) => _receiptQueue.run(() async {
        try {
          final contact =
              (await _contacts.getContact(contactId)).valueOrNull;
          if (contact == null) return;
          final ids = await _local.receiptCandidates(contactId);
          for (var i = 0; i < ids.length; i += ReadReceiptPlaintext.maxIds) {
            final batch = ids.sublist(
              i,
              min(i + ReadReceiptPlaintext.maxIds, ids.length),
            );
            final packet = await _remote.buildReadReceipt(
              messageIdsHex: batch,
              recipientIdHex: contact.id,
              recipientPublicKey: contact.publicKey,
            );
            await _local.queueReceipt(
              receiptId: packet.packetIdHex,
              contactId: contact.id,
              wire: packet.encode(),
              messageIds: batch,
            );
            _scheduleBackoff(packet.packetIdHex, attempts: 0);
            await _remote.send(packet);
          }
        } catch (e) {
          debugPrint('[chat] read receipt for $contactId failed: $e');
        }
      });

  /// Receipts that could not be built before the app was closed.
  Future<void> _resumeReceipts() async {
    try {
      for (final c in await _local.contactsAwaitingReceipts()) {
        await _flushReceipts(c);
      }
    } catch (e) {
      debugPrint('[chat] resuming receipts failed: $e');
    }
  }

  // ===========================================================================
  // Outbox retry
  // ===========================================================================

  Future<void> _retryOutbox({bool force = false}) async {
    if (_retrying) return;
    _retrying = true;
    try {
      final now = DateTime.now();
      // Expiry only every few minutes: an idle phone should not write to
      // the database on every timer tick.
      if (now.difference(_lastExpiry) > const Duration(minutes: 5)) {
        _lastExpiry = now;
        await _local.markFailedOlderThan(
          now.subtract(MeshConstants.packetMaxAge),
        );
        final stale =
            await _local.expireReceiptsOlderThan(now.subtract(_receiptMaxAge));
        for (final c in stale) {
          _scheduleReceipts(c, immediately: true);
        }
      }
      // Nobody in range → nothing to do until a neighbour shows up (which
      // triggers a forced retry anyway).
      if (!_remote.hasNeighbors) return;
      if (!await _local.hasPendingOutbox()) return;

      for (final pending in await _local.pendingOutgoing()) {
        final id = pending.message.id;
        final b = _backoff[id];
        if (!force && b != null && now.isBefore(b.nextAt)) continue;

        final handedTo = await _remote.resend(pending.wire);
        if (handedTo > 0 && pending.message.status == MessageStatus.queued) {
          await _local.markSent(id);
        }
        _scheduleBackoff(id, attempts: (b?.attempts ?? 0) + 1);
      }
      for (final receipt in await _local.pendingReceipts()) {
        final b = _backoff[receipt.id];
        if (!force && b != null && now.isBefore(b.nextAt)) continue;
        await _remote.resend(receipt.wire);
        _scheduleBackoff(receipt.id, attempts: (b?.attempts ?? 0) + 1);
      }
    } catch (e) {
      debugPrint('[chat] outbox retry failed: $e');
    } finally {
      _retrying = false;
    }
  }

  /// 20 s, 40 s, 80 s … capped at 5 minutes.
  void _scheduleBackoff(String id, {required int attempts}) {
    final base = MeshConstants.outboxRetryInterval.inSeconds;
    final seconds = min(base * pow(2, attempts).toInt(), 300);
    _backoff[id] = (
      attempts: attempts,
      nextAt: DateTime.now().add(Duration(seconds: seconds)),
    );
  }
}
