import 'dart:typed_data';

import '../../utils/binary.dart';
import '../../utils/bytes.dart';

/// Wire formats for distributed inference (see docs/ai/DISTRIBUTED_INFERENCE.md).
///
/// Two packet types carry them:
///
/// * [PacketType.aiCaps] — public broadcast, payload = [AiCapsPayload].
/// * [PacketType.ai] — unicast, payload = `senderPublicKey(32) || sealed box`
///   (same layout as a chat message), plaintext = [AiEnvelope].
///
/// Every decoder returns `null` on malformed input and never throws: these
/// bytes come from the network.

int _u64Hi(int v) => (v ~/ 0x100000000) & 0xFFFFFFFF;
int _u64Lo(int v) => v & 0xFFFFFFFF;

// =============================================================================
// AI_CAPS
// =============================================================================

/// "This phone shares its on-device model."
///
/// ```
/// capVer(1) flags(1) publicKey(32) modelId(str8) maxContext(u16)
/// battery(u8, 255 = unknown) queueLength(u8) queueCapacity(u8)
/// kbHash(8) adSeq(u32) [ttlSeconds(u16)]
/// ```
/// `ttlSeconds` (appended later, optional): how long this ad stays valid.
/// A provider in the background advertises less often and says so, so its
/// entry doesn't expire between two ads.
/// flags: bit0 charging · bit1 accepting requests · bit2 can retrieve
/// (has an embedding index of its knowledge base).
///
/// Newer versions may append fields; older decoders ignore trailing bytes.
/// The public key is included so a requester can encrypt a question right
/// away; it is checked against the sender id like an announce.
class AiCapsPayload {
  const AiCapsPayload({
    required this.publicKey,
    required this.modelId,
    required this.maxContext,
    required this.batteryPercent,
    required this.isCharging,
    required this.accepting,
    required this.queueLength,
    required this.queueCapacity,
    required this.kbHash,
    required this.canRetrieve,
    required this.adSeq,
    this.ttlSeconds = 0,
  });

  static const int version = 1;
  static const int kbHashLength = 8;
  static const int _flagCharging = 1;
  static const int _flagAccepting = 2;
  static const int _flagKb = 4;

  final Uint8List publicKey;
  final String modelId;
  final int maxContext;

  /// 0–100, or `null` when unknown.
  final int? batteryPercent;
  final bool isCharging;

  /// `false` while the queue is full or sharing is being switched off.
  final bool accepting;
  final int queueLength;
  final int queueCapacity;

  /// Content hash of the knowledge base bundled with this provider: equal
  /// hashes mean equal chunk ids.
  final Uint8List kbHash;

  /// It has an embedding index and can retrieve chunks for a requester.
  final bool canRetrieve;

  /// Monotonic per sender: older ads that arrive late are ignored.
  final int adSeq;

  /// Validity of this ad in seconds (0 = not given: use the default).
  final int ttlSeconds;

  Uint8List encode() {
    final w = ByteWriter()
      ..u8(version)
      ..u8((isCharging ? _flagCharging : 0) |
          (accepting ? _flagAccepting : 0) |
          (canRetrieve ? _flagKb : 0))
      ..raw(publicKey)
      ..str8(modelId)
      ..u16(maxContext.clamp(0, 0xFFFF))
      ..u8(batteryPercent?.clamp(0, 100) ?? 255)
      ..u8(queueLength.clamp(0, 255))
      ..u8(queueCapacity.clamp(0, 255))
      ..raw(_fixedHash(kbHash))
      ..u32(adSeq)
      ..u16(ttlSeconds.clamp(0, 0xFFFF));
    return w.toBytes();
  }

  static AiCapsPayload? decode(Uint8List bytes) {
    try {
      final r = ByteReader(bytes);
      final ver = r.u8();
      if (ver < 1) return null;
      final flags = r.u8();
      final publicKey = r.raw(32);
      final modelId = r.str8();
      final maxContext = r.u16();
      final battery = r.u8();
      final queueLength = r.u8();
      final queueCapacity = r.u8();
      final kbHash = r.raw(kbHashLength);
      final adSeq = r.u32();
      final ttl = r.remaining >= 2 ? r.u16() : 0;
      return AiCapsPayload(
        publicKey: publicKey,
        modelId: modelId,
        maxContext: maxContext,
        batteryPercent: battery > 100 ? null : battery,
        isCharging: flags & _flagCharging != 0,
        accepting: flags & _flagAccepting != 0,
        queueLength: queueLength,
        queueCapacity: queueCapacity,
        kbHash: kbHash,
        canRetrieve: flags & _flagKb != 0,
        adSeq: adSeq,
        ttlSeconds: ttl,
      );
    } on FormatException {
      return null;
    }
  }

  static Uint8List _fixedHash(Uint8List h) {
    final out = Uint8List(kbHashLength);
    out.setRange(0, h.length.clamp(0, kbHashLength), h);
    return out;
  }
}

// =============================================================================
// AI envelope (encrypted)
// =============================================================================

/// Message kinds inside an [AiEnvelope].
enum AiKind {
  requestPart(1),
  accepted(2),
  chunk(3),
  end(4),
  error(5),
  cancel(6),
  resume(7);

  const AiKind(this.code);
  final int code;

  static AiKind? fromCode(int c) {
    for (final k in values) {
      if (k.code == c) return k;
    }
    return null;
  }
}

/// Error codes of [AiErrorMsg].
enum AiErrorCode {
  busy(1),
  rateLimited(2),
  sharingDisabled(3),
  modelUnavailable(4),
  tooLarge(5),
  expired(6),
  hopLimit(7),
  cancelled(8),
  internal(9),
  badRequest(10);

  const AiErrorCode(this.code);
  final int code;

  /// Worth trying another provider (as opposed to a bad request).
  bool get retryElsewhere => switch (this) {
        busy ||
        rateLimited ||
        sharingDisabled ||
        modelUnavailable ||
        internal =>
          true,
        tooLarge || expired || hopLimit || cancelled || badRequest => false,
      };

  static AiErrorCode fromCode(int c) {
    for (final e in values) {
      if (e.code == c) return e;
    }
    return internal;
  }
}

/// Plaintext of a [PacketType.ai] packet:
/// `aiVer(1) kind(1) requestId(16) attempt(1) body`.
///
/// `attempt` grows by one every time the requester fails over to another
/// provider, so a late packet from an abandoned provider can be told apart.
class AiEnvelope {
  const AiEnvelope({
    required this.requestId,
    required this.attempt,
    required this.message,
  });

  static const int version = 1;
  static const int requestIdLength = 16;
  static const int headerLength = 19;

  final Uint8List requestId;
  final int attempt;
  final AiMessage message;

  String get requestIdHex => bytesToHex(requestId);

  Uint8List encode() {
    final w = ByteWriter()
      ..u8(version)
      ..u8(message.kind.code)
      ..raw(requestId)
      ..u8(attempt.clamp(0, 255));
    message.writeBody(w);
    return w.toBytes();
  }

  /// `null` for malformed data, unknown kinds or a newer major version.
  static AiEnvelope? decode(Uint8List bytes) {
    try {
      final r = ByteReader(bytes);
      if (r.u8() != version) return null;
      final kind = AiKind.fromCode(r.u8());
      final requestId = r.raw(requestIdLength);
      final attempt = r.u8();
      if (kind == null) return null;
      final message = switch (kind) {
        AiKind.requestPart => AiRequestPart._read(r),
        AiKind.accepted => AiAccepted(queuePosition: r.u8()),
        AiKind.chunk => AiChunk(seq: r.u32(), text: r.str16()),
        AiKind.end => AiEnd._read(r),
        AiKind.error =>
          AiErrorMsg(code: AiErrorCode.fromCode(r.u8()), message: r.str8()),
        AiKind.cancel => const AiCancel(),
        AiKind.resume => AiResume(fromSeq: r.u32()),
      };
      if (message == null) return null;
      return AiEnvelope(requestId: requestId, attempt: attempt, message: message);
    } on FormatException {
      return null;
    }
  }
}

sealed class AiMessage {
  const AiMessage();
  AiKind get kind;
  void writeBody(ByteWriter w);
}

/// One piece of a serialized [AiRequest]. Requests are split so each piece
/// fits one mesh packet (3.8 KB).
class AiRequestPart extends AiMessage {
  const AiRequestPart({
    required this.index,
    required this.count,
    required this.bytes,
  });

  /// Max bytes of request data per packet (leaves room for the 44-byte
  /// header, the sender key, nonce, MAC and envelope header).
  static const int maxPartBytes = 3000;
  static const int maxParts = 4;

  final int index;
  final int count;
  final Uint8List bytes;

  @override
  AiKind get kind => AiKind.requestPart;

  @override
  void writeBody(ByteWriter w) => w
    ..u8(index)
    ..u8(count)
    ..bytes16(bytes);

  static AiRequestPart? _read(ByteReader r) {
    final index = r.u8();
    final count = r.u8();
    final bytes = r.bytes16();
    if (count == 0 || count > maxParts || index >= count) return null;
    return AiRequestPart(index: index, count: count, bytes: bytes);
  }

  /// Splits a serialized request into parts. Throws [ArgumentError] when it
  /// is larger than [maxParts] × [maxPartBytes].
  static List<AiRequestPart> split(Uint8List data) {
    final count = (data.length / maxPartBytes).ceil().clamp(1, 1 << 20);
    if (count > maxParts) {
      throw ArgumentError('Request of ${data.length} bytes is too large');
    }
    return [
      for (var i = 0; i < count; i++)
        AiRequestPart(
          index: i,
          count: count,
          bytes: Uint8List.sublistView(
            data,
            i * maxPartBytes,
            ((i + 1) * maxPartBytes).clamp(0, data.length),
          ),
        ),
    ];
  }
}

/// Provider → requester: "got it, you are number N in my queue".
/// Resets the requester's first-token timer.
class AiAccepted extends AiMessage {
  const AiAccepted({required this.queuePosition});
  final int queuePosition;

  @override
  AiKind get kind => AiKind.accepted;

  @override
  void writeBody(ByteWriter w) => w.u8(queuePosition.clamp(0, 255));
}

/// A batch of generated text. `seq` starts at 0 and has no gaps.
class AiChunk extends AiMessage {
  const AiChunk({required this.seq, required this.text});
  final int seq;
  final String text;

  @override
  AiKind get kind => AiKind.chunk;

  @override
  void writeBody(ByteWriter w) => w
    ..u32(seq)
    ..str16(text);
}

/// A knowledge-base source the answer was based on.
class AiSourceRef {
  const AiSourceRef({
    required this.chunkId,
    required this.title,
    required this.section,
  });

  /// 8-byte stable chunk id (hex, 16 chars).
  final String chunkId;
  final String title;
  final String section;
}

/// End of the answer. [lastSeq] = seq of the last chunk (-1 = empty answer)
/// so the requester knows whether it is still missing something.
class AiEnd extends AiMessage {
  const AiEnd({
    required this.lastSeq,
    required this.outputTokens,
    required this.ttftMs,
    required this.generationMs,
    required this.queueMs,
    required this.modelId,
    this.sources = const [],
    this.fromKnowledgeBase = false,
  });

  final int lastSeq;
  final int outputTokens;
  final int ttftMs;
  final int generationMs;
  final int queueMs;
  final String modelId;
  final List<AiSourceRef> sources;
  final bool fromKnowledgeBase;

  @override
  AiKind get kind => AiKind.end;

  @override
  void writeBody(ByteWriter w) {
    w
      ..u32(lastSeq + 1) // 0 = no chunks
      ..u32(outputTokens)
      ..u32(ttftMs)
      ..u32(generationMs)
      ..u32(queueMs)
      ..str8(modelId)
      ..u8(fromKnowledgeBase ? 1 : 0)
      ..u8(sources.length.clamp(0, 8));
    for (final s in sources.take(8)) {
      w
        ..raw(_chunkIdBytes(s.chunkId))
        ..str8(s.title)
        ..str8(s.section);
    }
  }

  static AiEnd _read(ByteReader r) {
    final lastSeq = r.u32() - 1;
    final tokens = r.u32();
    final ttft = r.u32();
    final gen = r.u32();
    final queue = r.u32();
    final model = r.str8();
    final kb = r.u8() == 1;
    final n = r.u8();
    return AiEnd(
      lastSeq: lastSeq,
      outputTokens: tokens,
      ttftMs: ttft,
      generationMs: gen,
      queueMs: queue,
      modelId: model,
      fromKnowledgeBase: kb,
      sources: [
        for (var i = 0; i < n; i++)
          AiSourceRef(
            chunkId: bytesToHex(r.raw(8)),
            title: r.str8(),
            section: r.str8(),
          ),
      ],
    );
  }
}

class AiErrorMsg extends AiMessage {
  const AiErrorMsg({required this.code, this.message = ''});
  final AiErrorCode code;
  final String message;

  @override
  AiKind get kind => AiKind.error;

  @override
  void writeBody(ByteWriter w) => w
    ..u8(code.code)
    ..str8(message);
}

/// Requester → provider: stop and forget this request.
class AiCancel extends AiMessage {
  const AiCancel();

  @override
  AiKind get kind => AiKind.cancel;

  @override
  void writeBody(ByteWriter w) {}
}

/// Requester → provider: "I'm missing chunks from [fromSeq] on, send them
/// again" (the provider replays from its response log).
class AiResume extends AiMessage {
  const AiResume({required this.fromSeq});
  final int fromSeq;

  @override
  AiKind get kind => AiKind.resume;

  @override
  void writeBody(ByteWriter w) => w.u32(fromSeq);
}

// =============================================================================
// Request body (split into AiRequestParts)
// =============================================================================

/// How knowledge-base context travels with a request.
enum AiRagMode {
  /// Plain question.
  none(0),

  /// The requester retrieved chunks locally and sends only their ids; the
  /// provider has the same bundled knowledge base (same [kbHash]).
  refs(1),

  /// The requester has no index: the provider retrieves.
  providerRetrieves(2),

  /// Chunk text travels inline (knowledge bases differ).
  inline(3);

  const AiRagMode(this.code);
  final int code;

  static AiRagMode? fromCode(int c) {
    for (final m in values) {
      if (m.code == c) return m;
    }
    return null;
  }
}

/// Knowledge-base text sent inline.
class AiInlineChunk {
  const AiInlineChunk({
    required this.chunkId,
    required this.title,
    required this.section,
    required this.text,
  });
  final String chunkId;
  final String title;
  final String section;
  final String text;
}

/// A question for a remote provider.
///
/// Deliberately small: the user's typed question, optional knowledge-base
/// context and (on failover) the partial answer so far. **There is no field
/// for chat or assistant history** — see docs/ai/PLAN.md §0.
///
/// The origin is the authenticated sender id of the packet header, so it is
/// not repeated here.
///
/// ```
/// createdAtMs(u64) maxTokens(u16) hopLimit(u8) prompt(str16) ragMode(u8)
///   refs:   kbHash(8) n(u8) chunkId(8)·n
///   inline: n(u8) [chunkId(8) title(str8) section(str8) text(str16)]·n
/// continuation(str16)
/// ```
class AiRequest {
  const AiRequest({
    required this.createdAtMs,
    required this.maxTokens,
    required this.hopLimit,
    required this.prompt,
    this.ragMode = AiRagMode.none,
    Uint8List? kbHash,
    this.chunkIds = const [],
    this.inlineChunks = const [],
    this.continuation = '',
  }) : _kbHash = kbHash;

  final int createdAtMs;
  final int maxTokens;
  final int hopLimit;
  final String prompt;
  final AiRagMode ragMode;
  final Uint8List? _kbHash;
  Uint8List get kbHash => _kbHash ?? Uint8List(0);
  final List<String> chunkIds;
  final List<AiInlineChunk> inlineChunks;

  /// Answer text received so far from a provider that went away; the new
  /// provider continues from here instead of starting over.
  final String continuation;

  AiRequest withContinuation(String text) => AiRequest(
        createdAtMs: createdAtMs,
        maxTokens: maxTokens,
        hopLimit: hopLimit,
        prompt: prompt,
        ragMode: ragMode,
        kbHash: _kbHash,
        chunkIds: chunkIds,
        inlineChunks: inlineChunks,
        continuation: text,
      );

  Uint8List encode() {
    final w = ByteWriter()
      ..u32(_u64Hi(createdAtMs))
      ..u32(_u64Lo(createdAtMs))
      ..u16(maxTokens.clamp(0, 0xFFFF))
      ..u8(hopLimit.clamp(0, 255))
      ..str16(prompt)
      ..u8(ragMode.code);
    switch (ragMode) {
      case AiRagMode.refs:
        w
          ..raw(AiCapsPayload._fixedHash(kbHash))
          ..u8(chunkIds.length.clamp(0, 16));
        for (final id in chunkIds.take(16)) {
          w.raw(_chunkIdBytes(id));
        }
      case AiRagMode.inline:
        w.u8(inlineChunks.length.clamp(0, 16));
        for (final c in inlineChunks.take(16)) {
          w
            ..raw(_chunkIdBytes(c.chunkId))
            ..str8(c.title)
            ..str8(c.section)
            ..str16(c.text);
        }
      case AiRagMode.none || AiRagMode.providerRetrieves:
        break;
    }
    w.str16(continuation);
    return w.toBytes();
  }

  static AiRequest? decode(Uint8List bytes) {
    try {
      final r = ByteReader(bytes);
      final hi = r.u32();
      final lo = r.u32();
      final maxTokens = r.u16();
      final hopLimit = r.u8();
      final prompt = r.str16();
      final mode = AiRagMode.fromCode(r.u8());
      if (mode == null) return null;
      var kbHash = Uint8List(0);
      var ids = <String>[];
      var inline = <AiInlineChunk>[];
      switch (mode) {
        case AiRagMode.refs:
          kbHash = r.raw(AiCapsPayload.kbHashLength);
          final n = r.u8();
          ids = [for (var i = 0; i < n; i++) bytesToHex(r.raw(8))];
        case AiRagMode.inline:
          final n = r.u8();
          inline = [
            for (var i = 0; i < n; i++)
              AiInlineChunk(
                chunkId: bytesToHex(r.raw(8)),
                title: r.str8(),
                section: r.str8(),
                text: r.str16(),
              ),
          ];
        case AiRagMode.none || AiRagMode.providerRetrieves:
          break;
      }
      final continuation = r.str16();
      return AiRequest(
        createdAtMs: hi * 0x100000000 + lo,
        maxTokens: maxTokens,
        hopLimit: hopLimit,
        prompt: prompt,
        ragMode: mode,
        kbHash: kbHash,
        chunkIds: ids,
        inlineChunks: inline,
        continuation: continuation,
      );
    } on FormatException {
      return null;
    }
  }
}

/// Chunk ids are 16 hex chars (8 bytes). Anything else is zero-padded.
Uint8List _chunkIdBytes(String hex) {
  final out = Uint8List(8);
  try {
    final b = hexToBytes(hex);
    out.setRange(0, b.length.clamp(0, 8), b);
  } on FormatException {
    // leave zeros
  }
  return out;
}
