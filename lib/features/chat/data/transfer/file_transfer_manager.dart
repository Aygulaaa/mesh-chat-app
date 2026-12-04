import 'dart:async';
import 'dart:collection';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../../../../core/constants/mesh_constants.dart';
import '../../../../core/mesh/protocol/mesh_packet.dart';
import '../../../../core/mesh/protocol/message_content.dart';
import '../../../../core/storage/media_store.dart';
import '../../../../core/utils/bytes.dart';
import '../../../../core/utils/serial_queue.dart';
import '../../../contacts/domain/repositories/contact_repository.dart';
import '../../domain/entities/chat_message.dart';
import '../datasources/attachment_local_data_source.dart';
import '../datasources/chat_mesh_data_source.dart';
import '../models/attachment_record.dart';
import 'transfer_stats.dart';

class _Incoming {
  _Incoming(this.rec, this.senderPublicKey, DateTime now)
      : nextRequestAt = now.add(MeshConstants.transferStallTimeout);

  final AttachmentRecord rec;
  final Uint8List senderPublicKey;
  final SerialQueue queue = SerialQueue();
  DateTime nextRequestAt;
  Duration backoff = MeshConstants.transferStallTimeout;
  bool dirty = false;

  // Measurements for [TransferStat].
  DateTime? firstChunkAt;
  int maxHops = 0;
  int requests = 0;
  int duplicates = 0;
}

/// Sender-side measurements of one outgoing transfer.
class _OutgoingStats {
  _OutgoingStats(this.startedAt);
  final DateTime startedAt;
  int chunksSent = 0;
  int requests = 0;
}

/// Moves files through the mesh as encrypted chunks.
///
/// ### Protocol
/// 1. The sender sends a normal encrypted **message** whose content is an
///    [AttachmentManifest]: size, chunk count, SHA-256, mime, a tiny preview.
///    It goes through the outbox like any text, so it is retried until ACKed.
/// 2. The sender then pushes every chunk once (`PacketType.chunk`), each
///    encrypted separately and bound to `(transferId, index)`.
/// 3. The receiver writes chunks at their offset (any order) and keeps a
///    bitmap. If nothing arrives for a few seconds it sends an encrypted
///    **chunk request** listing the missing ranges, with exponential backoff.
///    The sender resends just those chunks (*selective repeat*).
/// 4. When all chunks are there and the SHA-256 matches, the receiver ACKs
///    the manifest message → the sender sees ✓✓.
///
/// Everything is persisted, so transfers resume after an app restart or
/// when people come back into range.
class FileTransferManager {
  FileTransferManager({
    required ChatMeshDataSource remote,
    required AttachmentLocalDataSource attachments,
    required MediaStore store,
    required ContactRepository contacts,
    TransferStatsLog? stats,
    DateTime Function()? clock,
  })  : _remote = remote,
        _attachments = attachments,
        _store = store,
        _contacts = contacts,
        _stats = stats,
        _now = clock ?? DateTime.now;

  final ChatMeshDataSource _remote;
  final AttachmentLocalDataSource _attachments;
  final MediaStore _store;
  final ContactRepository _contacts;
  final TransferStatsLog? _stats;
  final DateTime Function() _now;

  /// Outgoing transfers started since launch (a transfer resumed after a
  /// restart has no start time and is not measured).
  final Map<String, _OutgoingStats> _sendStats = {};

  /// Called when an incoming file is complete and verified (→ send ACK).
  Future<void> Function(AttachmentRecord rec)? onIncomingComplete;

  // Outgoing: transfers and the chunks still to push, round-robin.
  final Map<String, AttachmentRecord> _outgoing = {};
  final LinkedHashMap<String, SplayTreeSet<int>> _pumpQueue = LinkedHashMap();
  final Set<String> _outgoingDirty = {};
  bool _pumping = false;

  // Incoming transfers in progress.
  final Map<String, _Incoming> _incoming = {};

  /// Chunks that overtook their manifest: transferId → packets.
  final Map<String, ({DateTime at, List<MeshPacket> packets})> _early = {};

  final Map<String, Uint8List> _keyCache = {};
  Timer? _tick;
  bool _timerEnabled = false;
  DateTime _lastSave = DateTime.fromMillisecondsSinceEpoch(0);

  /// [startTimer] is false in tests, which drive [tick] by hand.
  Future<void> init({bool startTimer = true}) async {
    for (final rec in await _attachments.unfinished(outgoing: false)) {
      final key = await _publicKeyOf(rec.contactId);
      if (key != null) _incoming[rec.transferId] = _Incoming(rec, key, _now());
    }
    for (final rec in await _attachments.unfinished(outgoing: true)) {
      _outgoing[rec.transferId] = rec;
      if (rec.doneCount < rec.chunkCount) {
        _enqueue(rec.transferId, rec.doneCount, rec.chunkCount);
      }
    }
    _timerEnabled = startTimer;
    _wake();
    unawaited(_pump());
  }

  void dispose() {
    _timerEnabled = false;
    _tick?.cancel();
    _tick = null;
  }

  /// The housekeeping timer only runs while a transfer is in progress. An
  /// idle phone has no 2-second wake-ups.
  void _wake() {
    if (!_timerEnabled || _tick != null) return;
    if (_incoming.isEmpty && _outgoingDirty.isEmpty) return;
    _tick = Timer.periodic(const Duration(seconds: 2), (_) => tick());
  }


  // ===========================================================================
  // Outgoing
  // ===========================================================================

  /// Starts pushing all chunks of a freshly prepared outgoing transfer.
  void startOutgoing(AttachmentRecord rec) {
    _outgoing[rec.transferId] = rec;
    _enqueue(rec.transferId, 0, rec.chunkCount);
    unawaited(_pump());
  }

  /// The recipient ACKed the manifest = file fully received and verified.
  Future<void> onDelivered(String messageId) async {
    final rec = await _attachments.byMessageId(messageId);
    if (rec == null || !rec.outgoing) return;
    _pumpQueue.remove(rec.transferId);
    _outgoing.remove(rec.transferId);
    await _attachments.markCompleteByMessage(messageId);
    final m = _sendStats.remove(rec.transferId);
    if (m != null) {
      await _record(TransferStat(
        outgoing: true,
        kind: rec.kind.name,
        bytes: rec.size,
        chunks: rec.chunkCount,
        elapsedMs: _now().difference(m.startedAt).inMilliseconds,
        hops: -1,
        requests: m.requests,
        extraChunks: (m.chunksSent - rec.chunkCount).clamp(0, 1 << 30),
        finishedAt: _now(),
      ));
    }
  }

  void onNeighborJoined() => unawaited(_pump());

  Future<void> onChunkRequest(MeshPacket packet) async {
    final key = await _publicKeyOf(packet.senderHex);
    if (key == null) return;
    final req = await _remote.openChunkRequest(packet, key);
    if (req == null) return;
    final rec = _outgoing[req.transferIdHex] ??
        await _attachments.get(req.transferIdHex);
    // Only the intended recipient may ask for chunks of this file.
    if (rec == null || !rec.outgoing || rec.contactId != packet.senderHex) {
      return;
    }
    if (rec.status == AttachmentStatus.complete) return;
    _outgoing[rec.transferId] = rec;
    _sendStats[rec.transferId]?.requests += 1;
    var budget = MeshConstants.maxChunksPerRequest;
    for (final (start, count) in req.ranges) {
      final end = min(start + count, rec.chunkCount);
      final take = min(end - start, budget);
      if (take <= 0) continue;
      _enqueue(rec.transferId, start, start + take);
      budget -= take;
      if (budget <= 0) break;
    }
    unawaited(_pump());
  }

  void _enqueue(String transferId, int from, int to) {
    final set = _pumpQueue.putIfAbsent(transferId, SplayTreeSet<int>.new);
    for (var i = from; i < to; i++) {
      set.add(i);
    }
  }

  /// Sends queued chunks one at a time, rotating between transfers so a big
  /// video does not starve a voice note. Text messages are sent directly by
  /// the repository and slip in between chunks.
  Future<void> _pump() async {
    if (_pumping) return;
    _pumping = true;
    try {
      while (_pumpQueue.isNotEmpty && _remote.hasNeighbors) {
        final id = _pumpQueue.keys.first;
        final pending = _pumpQueue.remove(id)!;
        if (pending.isEmpty) continue;
        final index = pending.first;
        pending.remove(index);
        if (pending.isNotEmpty) _pumpQueue[id] = pending; // to the back

        final rec = _outgoing[id];
        if (rec == null) continue;
        final key = await _publicKeyOf(rec.contactId);
        if (key == null) continue;
        try {
          final data =
              await _store.readChunk(rec.localPath, index, rec.chunkSize);
          final packet = await _remote.buildChunk(
            recipientIdHex: rec.contactId,
            recipientPublicKey: key,
            transferIdHex: id,
            index: index,
            data: data,
          );
          await _remote.send(packet);
        } catch (e) {
          debugPrint('[transfer] chunk $index of $id failed: $e');
          continue;
        }
        if (index == 0 && rec.doneCount == 0) _sendStats[id] = _OutgoingStats(_now());
        _sendStats[id]?.chunksSent += 1;
        if (index + 1 > rec.doneCount) {
          rec.doneCount = index + 1;
          _outgoingDirty.add(id);
          _wake();
        }
        await _maybeSave();
      }
    } finally {
      _pumping = false;
      await _maybeSave(force: true);
    }
  }

  // ===========================================================================
  // Incoming
  // ===========================================================================

  /// Handles a manifest. Returns `true` if the file is already complete
  /// (the caller should ACK right away).
  Future<bool> onManifest({
    required String messageIdHex,
    required String senderIdHex,
    required Uint8List senderPublicKey,
    required AttachmentManifest manifest,
  }) async {
    final id = bytesToHex(manifest.transferId);
    final active = _incoming[id];
    if (active != null) {
      // A retransmitted manifest = "do you have everything?" → ask now.
      active.nextRequestAt = _now();
      return false;
    }
    final existing = await _attachments.get(id);
    if (existing != null) {
      if (existing.status == AttachmentStatus.complete) return true;
      if (existing.outgoing || existing.contactId != senderIdHex) return false;
      _incoming[id] = _Incoming(existing, senderPublicKey, _now())
        ..nextRequestAt = _now();
      _wake();
      return false;
    }

    if (!_isValid(manifest)) {
      debugPrint('[transfer] rejected invalid manifest $id');
      return false;
    }

    final path = _store.pathForTransfer(id, manifest.fileName);
    await _store.allocate(path);
    final rec = AttachmentRecord(
      transferId: id,
      messageId: messageIdHex,
      contactId: senderIdHex,
      outgoing: false,
      kind: kindOf(manifest.kind),
      mime: manifest.mime,
      fileName: manifest.fileName,
      size: manifest.sizeBytes,
      chunkSize: manifest.chunkSize,
      chunkCount: manifest.chunkCount,
      sha256: manifest.sha256,
      localPath: path,
      status: AttachmentStatus.receiving,
      createdAt: _now(),
      durationMs: manifest.durationMs,
      width: manifest.width,
      height: manifest.height,
      thumbnail: manifest.thumbnail.isEmpty ? null : manifest.thumbnail,
      waveform: manifest.waveform.isEmpty ? null : manifest.waveform,
    );
    await _attachments.insert(rec);

    if (rec.chunkCount == 0) {
      rec.status = AttachmentStatus.complete;
      await _attachments.saveProgress(rec);
      return true;
    }
    _incoming[id] = _Incoming(rec, senderPublicKey, _now());
    _wake();

    // Replay chunks that arrived before the manifest.
    final early = _early.remove(id);
    if (early != null) {
      for (final p in early.packets) {
        await onChunk(p);
      }
    }
    return false;
  }

  Future<void> onChunk(MeshPacket packet) async {
    final id = _remote.chunkTransferId(packet);
    if (id == null) return;
    final inc = _incoming[id];
    if (inc == null) {
      _stashEarly(id, packet);
      return;
    }
    if (inc.rec.contactId != packet.senderHex) return;
    try {
      await inc.queue.run(() => _writeChunk(inc, packet));
    } catch (e) {
      debugPrint('[transfer] ${inc.rec.transferId}: chunk not stored: $e');
    }
  }

  Future<void> _writeChunk(_Incoming inc, MeshPacket packet) async {
    final rec = inc.rec;
    if (rec.status != AttachmentStatus.receiving) return;
    final chunk = await _remote.openChunk(packet, inc.senderPublicKey);
    if (chunk == null || chunk.index >= rec.chunkCount) return;
    if (packet.hops > inc.maxHops) inc.maxHops = packet.hops;
    if (rec.hasChunk(chunk.index)) {
      inc.duplicates += 1;
      return;
    }

    final expected = chunk.index < rec.chunkCount - 1
        ? rec.chunkSize
        : rec.size - rec.chunkSize * (rec.chunkCount - 1);
    if (chunk.data.length != expected) return;

    await _store.writeChunk(rec.localPath, chunk.index, rec.chunkSize, chunk.data);
    inc.firstChunkAt ??= _now();
    rec
      ..setChunk(chunk.index)
      ..doneCount += 1;
    inc
      ..dirty = true
      ..backoff = MeshConstants.transferStallTimeout
      ..nextRequestAt = _now().add(MeshConstants.transferStallTimeout);

    if (rec.doneCount >= rec.chunkCount) {
      await _complete(inc);
    } else {
      await _maybeSave();
    }
  }

  Future<void> _complete(_Incoming inc) async {
    final rec = inc.rec;
    if (rec.status != AttachmentStatus.receiving) return;
    final hash = await _store.sha256OfFile(rec.localPath);
    if (!bytesEqual(hash, rec.sha256)) {
      debugPrint('[transfer] ${rec.transferId}: hash mismatch, restarting');
      rec.clearBitmap();
      inc.nextRequestAt = _now();
      await _attachments.saveProgress(rec);
      return;
    }
    rec.status = AttachmentStatus.complete;
    _incoming.remove(rec.transferId);
    await _attachments.saveProgress(rec);
    final started = inc.firstChunkAt;
    if (started != null) {
      await _record(TransferStat(
        outgoing: false,
        kind: rec.kind.name,
        bytes: rec.size,
        chunks: rec.chunkCount,
        elapsedMs: _now().difference(started).inMilliseconds,
        hops: inc.maxHops,
        requests: inc.requests,
        extraChunks: inc.duplicates,
        finishedAt: _now(),
      ));
    }
    await onIncomingComplete?.call(rec);
  }

  Future<void> _record(TransferStat s) async {
    debugPrint('[transfer] ${s.outgoing ? 'sent' : 'received'} ${s.kind} '
        '${s.bytes} B in ${s.elapsedMs} ms = ${s.kbPerSecond.toStringAsFixed(1)} KB/s, '
        'hops ${s.hops}, requests ${s.requests}, extra chunks ${s.extraChunks}');
    try {
      await _stats?.add(s);
    } catch (e) {
      debugPrint('[transfer] stats not saved: $e');
    }
  }

  void _stashEarly(String id, MeshPacket packet) {
    final now = _now();
    _early.removeWhere(
      (_, v) => now.difference(v.at) > const Duration(minutes: 2),
    );
    if (_early.length > 16 && !_early.containsKey(id)) return;
    final entry = _early.putIfAbsent(id, () => (at: now, packets: []));
    if (entry.packets.length < 64) entry.packets.add(packet);
  }

  // ===========================================================================
  // Timers & persistence
  // ===========================================================================

  /// Periodic housekeeping: persist progress, ask for missing chunks.
  @visibleForTesting
  Future<void> tick() async {
    await _maybeSave();
    if (_incoming.isEmpty && _outgoingDirty.isEmpty) {
      _tick?.cancel();
      _tick = null;
      return;
    }
    await _verifyFullyReceived();
    if (!_remote.hasNeighbors) return;
    final now = _now();
    for (final inc in _incoming.values.toList()) {
      final rec = inc.rec;
      if (now.difference(rec.createdAt) > MeshConstants.packetMaxAge) {
        rec.status = AttachmentStatus.failed;
        _incoming.remove(rec.transferId);
        await _attachments.saveProgress(rec);
        continue;
      }
      if (now.isBefore(inc.nextRequestAt)) continue;

      final ranges =
          rec.missingRanges(maxChunks: MeshConstants.maxChunksPerRequest);
      if (ranges.isEmpty) continue;
      try {
        final req = await _remote.buildChunkRequest(
          recipientIdHex: rec.contactId,
          recipientPublicKey: inc.senderPublicKey,
          transferIdHex: rec.transferId,
          ranges: ranges,
        );
        await _remote.send(req);
        inc.requests += 1;
      } catch (e) {
        debugPrint('[transfer] request failed: $e');
      }
      inc
        ..nextRequestAt = now.add(inc.backoff)
        ..backoff = Duration(
          seconds: min(
            inc.backoff.inSeconds * 2,
            MeshConstants.transferMaxBackoff.inSeconds,
          ),
        );
    }
  }

  /// Finishes transfers that already hold every chunk but were never
  /// verified: the app was closed while hashing, or verification threw.
  /// Without this they sit at 100 % forever, because there is nothing left
  /// to ask the sender for and no new chunk will trigger [_complete].
  Future<void> _verifyFullyReceived() async {
    for (final inc in _incoming.values.toList()) {
      if (inc.rec.missingRanges(maxChunks: 1).isNotEmpty) continue;
      try {
        await inc.queue.run(() => _complete(inc));
      } catch (e) {
        debugPrint('[transfer] ${inc.rec.transferId}: verify failed: $e');
      }
    }
  }

  /// Progress is persisted at most once a second (UI reads it from the DB).
  Future<void> _maybeSave({bool force = false}) async {
    final now = _now();
    if (!force && now.difference(_lastSave) < const Duration(seconds: 1)) {
      return;
    }
    _lastSave = now;
    for (final inc in _incoming.values) {
      if (inc.dirty) {
        inc.dirty = false;
        await _attachments.saveProgress(inc.rec);
      }
    }
    for (final id in _outgoingDirty.toList()) {
      final rec = _outgoing[id];
      if (rec != null) await _attachments.saveProgress(rec);
    }
    _outgoingDirty.clear();
  }

  // ===========================================================================

  Future<Uint8List?> _publicKeyOf(String contactId) async {
    final cached = _keyCache[contactId];
    if (cached != null) return cached;
    final c = (await _contacts.getContact(contactId)).valueOrNull;
    if (c == null) return null;
    return _keyCache[contactId] = c.publicKey;
  }

  static bool _isValid(AttachmentManifest m) {
    if (m.sizeBytes > MeshConstants.maxAttachmentBytes) return false;
    if (m.chunkSize <= 0 || m.chunkSize > 4096) return false;
    return m.chunkCount == (m.sizeBytes / m.chunkSize).ceil();
  }

  static AttachmentKind kindOf(AttachmentWireKind k) => switch (k) {
        AttachmentWireKind.image => AttachmentKind.image,
        AttachmentWireKind.video => AttachmentKind.video,
        AttachmentWireKind.audio => AttachmentKind.audio,
        AttachmentWireKind.file => AttachmentKind.file,
        AttachmentWireKind.sticker => AttachmentKind.sticker,
      };

  static AttachmentWireKind wireKindOf(AttachmentKind k) => switch (k) {
        AttachmentKind.image => AttachmentWireKind.image,
        AttachmentKind.video => AttachmentWireKind.video,
        AttachmentKind.audio => AttachmentWireKind.audio,
        AttachmentKind.file => AttachmentWireKind.file,
        AttachmentKind.sticker => AttachmentWireKind.sticker,
      };
}
