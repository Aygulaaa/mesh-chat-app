import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mesh_chat_app/core/constants/mesh_constants.dart';
import 'package:mesh_chat_app/core/crypto/crypto_service.dart';
import 'package:mesh_chat_app/core/error/failures.dart';
import 'package:mesh_chat_app/core/mesh/mesh_node.dart';
import 'package:mesh_chat_app/core/mesh/protocol/mesh_packet.dart';
import 'package:mesh_chat_app/core/mesh/protocol/message_content.dart';
import 'package:mesh_chat_app/core/mesh/protocol/packet_payloads.dart';
import 'package:mesh_chat_app/core/storage/media_store.dart';
import 'package:mesh_chat_app/core/utils/bytes.dart';
import 'package:mesh_chat_app/core/utils/result.dart';
import 'package:mesh_chat_app/features/chat/data/datasources/attachment_local_data_source.dart';
import 'package:mesh_chat_app/features/chat/data/datasources/chat_mesh_data_source.dart';
import 'package:mesh_chat_app/features/chat/data/models/attachment_record.dart';
import 'package:mesh_chat_app/features/chat/data/transfer/file_transfer_manager.dart';
import 'package:mesh_chat_app/features/chat/data/transfer/transfer_stats.dart';
import 'package:mesh_chat_app/features/chat/domain/entities/chat_message.dart';
import 'package:mesh_chat_app/features/contacts/domain/entities/contact.dart';
import 'package:mesh_chat_app/features/contacts/domain/repositories/contact_repository.dart';

import '../../helpers/fake_network.dart';

/// In-memory stand-in for the SQLite attachments table.
class MemAttachments implements AttachmentLocalDataSource {
  final Map<String, AttachmentRecord> rows = {};

  @override
  Future<void> insert(AttachmentRecord r) async => rows[r.transferId] ??= r;
  @override
  Future<AttachmentRecord?> get(String id) async => rows[id];
  @override
  Future<AttachmentRecord?> byMessageId(String id) async =>
      rows.values.where((r) => r.messageId == id).firstOrNull;
  @override
  Future<List<AttachmentRecord>> unfinished({required bool outgoing}) async =>
      rows.values
          .where((r) =>
              r.outgoing == outgoing &&
              r.status != AttachmentStatus.complete &&
              r.status != AttachmentStatus.failed)
          .toList();
  @override
  Future<void> saveProgress(AttachmentRecord r) async => rows[r.transferId] = r;
  @override
  Future<void> saveThumbnail(String id, Uint8List thumbnail) async {}
  @override
  Future<void> markCompleteByMessage(String messageId) async {
    for (final r in rows.values) {
      if (r.messageId == messageId && r.outgoing) {
        r.status = AttachmentStatus.complete;
      }
    }
  }
}

class MemContacts implements ContactRepository {
  final Map<String, Contact> byId = {};

  @override
  Future<Result<Contact>> getContact(String id) async => byId[id] == null
      ? Result.err(NotFoundFailure(id))
      : Result.ok(byId[id]!);

  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError();
}

class Phone {
  Phone(this.name, this.crypto, this.transport, this.node, this.chat,
      this.transfers, this.contacts, this.store, this.stats);

  final String name;
  final CryptoService crypto;
  final FakeTransport transport;
  final MeshNode node;
  final ChatMeshDataSource chat;
  final FileTransferManager transfers;
  final MemContacts contacts;
  final MediaStore store;
  final TransferStatsLog stats;
  final completed = <AttachmentRecord>[];

  String get id => bytesToHex(crypto.myNodeId);

  static Future<Phone> create(
    String name,
    FakeRadio radio,
    Directory root,
    DateTime Function() clock,
  ) async {
    final crypto = CryptoService()..useIdentity(await CryptoService().generateIdentityKeys());
    final transport = FakeTransport(name, radio);
    final node = MeshNode(transport: transport);
    final chat = ChatMeshDataSource(node: node, crypto: crypto);
    final contacts = MemContacts();
    final store = MediaStore(Directory('${root.path}/$name'));
    await store.ensureDirs();
    final stats = TransferStatsLog(File('${root.path}/$name/stats.jsonl'));
    final transfers = FileTransferManager(
      remote: chat,
      attachments: MemAttachments(),
      store: store,
      contacts: contacts,
      stats: stats,
      clock: clock,
    );
    final phone = Phone(
        name, crypto, transport, node, chat, transfers, contacts, store, stats);
    transfers.onIncomingComplete = (r) async => phone.completed.add(r);

    // Minimal version of what ChatRepositoryImpl does with the inbox.
    node.inbox.listen((p) async {
      switch (p.type) {
        case PacketType.chunk:
          await transfers.onChunk(p);
        case PacketType.chunkRequest:
          await transfers.onChunkRequest(p);
        case PacketType.message:
          final m = await chat.openMessage(p);
          if (m?.content case final AttachmentManifest manifest) {
            await transfers.onManifest(
              messageIdHex: p.packetIdHex,
              senderIdHex: p.senderHex,
              senderPublicKey: m!.senderPublicKey,
              manifest: manifest,
            );
          }
        default:
      }
    });
    await node.start(
      localNodeId: crypto.myNodeId,
      announcePayload: AnnouncePayload(
        publicKey: crypto.myPublicKey,
        displayName: name,
      ).encode(),
    );
    await transfers.init(startTimer: false);
    return phone;
  }

  void knows(Phone other) => contacts.byId[other.id] = Contact(
        id: other.id,
        publicKey: other.crypto.myPublicKey,
        displayName: other.name,
        isVerified: true,
      );

  /// Prepares an outgoing transfer of [bytes] and sends manifest + chunks.
  Future<AttachmentRecord> sendFile(Phone to, Uint8List bytes) async {
    final transferId = bytesToHex(randomBytes(16));
    final path = store.pathForTransfer(transferId, 'data.bin');
    await File(path).writeAsBytes(bytes);
    final sha = await store.sha256OfFile(path);
    final count = (bytes.length / MeshConstants.chunkSize).ceil();
    final manifest = AttachmentManifest(
      kind: AttachmentWireKind.file,
      transferId: hexToBytes(transferId),
      sizeBytes: bytes.length,
      chunkSize: MeshConstants.chunkSize,
      chunkCount: count,
      sha256: sha,
      mime: 'application/octet-stream',
      fileName: 'data.bin',
    );
    final packet = await chat.buildMessage(
      recipientIdHex: to.id,
      recipientPublicKey: to.crypto.myPublicKey,
      content: manifest,
    );
    final rec = AttachmentRecord(
      transferId: transferId,
      messageId: packet.packetIdHex,
      contactId: to.id,
      outgoing: true,
      kind: AttachmentKind.file,
      mime: 'application/octet-stream',
      fileName: 'data.bin',
      size: bytes.length,
      chunkSize: MeshConstants.chunkSize,
      chunkCount: count,
      sha256: sha,
      localPath: path,
      status: AttachmentStatus.uploading,
      createdAt: DateTime.now(),
    );
    await node.send(packet);
    await settle();
    transfers.startOutgoing(rec);
    return rec;
  }
}

void main() {
  late Directory tmp;
  late FakeRadio radio;
  late DateTime now;
  late Phone alice, bob, carol;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('mesh_transfer_test');
    radio = FakeRadio(mtu: 182);
    now = DateTime.now();
    DateTime clock() => now;
    alice = await Phone.create('alice', radio, tmp, clock);
    bob = await Phone.create('bob', radio, tmp, clock);
    carol = await Phone.create('carol', radio, tmp, clock);
    alice.knows(carol);
    carol.knows(alice);
    // alice ── bob ── carol
    radio.link(alice.transport, bob.transport);
    radio.link(bob.transport, carol.transport);
    await settle();
  });

  tearDown(() async {
    for (final p in [alice, bob, carol]) {
      p.transfers.dispose();
      await p.node.stop();
    }
    await tmp.delete(recursive: true);
  });

  Uint8List randomFile(int size) => randomBytes(size);

  /// Lets the transfer run; on a lossy radio, advances time so the receiver
  /// notices the stall and asks for the missing chunks.
  Future<void> runUntilComplete(Phone receiver, {int rounds = 40}) async {
    for (var i = 0; i < rounds && receiver.completed.isEmpty; i++) {
      for (var j = 0; j < 10 && receiver.completed.isEmpty; j++) {
        await settle();
      }
      now = now.add(const Duration(seconds: 10));
      await receiver.transfers.tick();
    }
  }

  test('a 60 KB file crosses two hops in encrypted chunks', () async {
    final data = randomFile(60 * 1024 + 123); // not a multiple of chunkSize
    final rec = await alice.sendFile(carol, data);
    await runUntilComplete(carol);

    expect(carol.completed, hasLength(1));
    final got = carol.completed.single;
    expect(got.transferId, rec.transferId);
    expect(await File(got.localPath).readAsBytes(), data);
  });

  // A chunk is ~12 frames per hop here, so 3% frame loss loses roughly
  // half of all chunks on a 2-hop path. Real BLE writes/indications are
  // acknowledged by the link layer, so this is far worse than reality.
  test('selective repeat recovers from a radio losing 3% of frames', () async {
    final data = randomFile(48 * 1024);
    // Manifest goes through the outbox (retried until ACKed) in the real app;
    // here it is sent once on a clean radio, then the chunks face the loss.
    radio.dropRate = 0;
    final rec = await alice.sendFile(carol, data);
    radio.dropRate = 0.03;

    await runUntilComplete(carol, rounds: 80);

    expect(carol.completed, hasLength(1), reason: 'transfer never completed');
    expect(await File(carol.completed.single.localPath).readAsBytes(), data);
    expect(rec.transferId, carol.completed.single.transferId);
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('a download holding every chunk but never verified completes', () async {
    // The app was closed while hashing the finished file: the row says
    // "receiving" with every chunk present. Nothing will arrive any more,
    // so the next tick must verify it instead of showing 100 % forever.
    final data = randomFile(10 * 1024 + 7);
    final transferId = bytesToHex(randomBytes(16));
    final path = carol.store.pathForTransfer(transferId, 'photo.jpg');
    await File(path).writeAsBytes(data);
    final count = (data.length / MeshConstants.chunkSize).ceil();
    final rec = AttachmentRecord(
      transferId: transferId,
      messageId: bytesToHex(randomBytes(16)),
      contactId: alice.id,
      outgoing: false,
      kind: AttachmentKind.image,
      mime: 'image/jpeg',
      fileName: 'photo.jpg',
      size: data.length,
      chunkSize: MeshConstants.chunkSize,
      chunkCount: count,
      sha256: await carol.store.sha256OfFile(path),
      localPath: path,
      status: AttachmentStatus.receiving,
      createdAt: now,
      doneCount: count,
    );
    for (var i = 0; i < count; i++) {
      rec.setChunk(i);
    }
    final rows = MemAttachments()..rows[transferId] = rec;
    final restarted = FileTransferManager(
      remote: carol.chat,
      attachments: rows,
      store: carol.store,
      contacts: carol.contacts,
      clock: () => now,
    );
    final done = <AttachmentRecord>[];
    restarted.onIncomingComplete = (r) async => done.add(r);
    await restarted.init(startTimer: false);

    await restarted.tick();

    expect(done.map((r) => r.transferId), [transferId]);
    expect(rows.rows[transferId]!.status, AttachmentStatus.complete);
    restarted.dispose();
  });

  test('stored attachment paths are re-rooted into the current media folder',
      () {
    // iOS moves the app container on every install/update.
    const old = '/var/mobile/Containers/Data/Application/OLD/Documents/'
        'media/ab12.jpg';
    expect(
      MediaStore.resolveIn('/new/Documents/media', old),
      '/new/Documents/media/ab12.jpg',
    );
    expect(
      MediaStore.resolveIn('/new/Documents/media', 'ab12.jpg'),
      '/new/Documents/media/ab12.jpg',
    );
  });

  test('both ends record the speed of a finished transfer', () async {
    final data = randomFile(20 * 1024);
    final rec = await alice.sendFile(carol, data);
    await runUntilComplete(carol);
    expect(carol.completed, hasLength(1));

    final received = (await carol.stats.recent()).single;
    expect(received.outgoing, isFalse);
    expect(received.bytes, data.length);
    expect(received.chunks, rec.chunkCount);
    expect(received.hops, 1, reason: 'one relay (bob) between alice and carol');
    expect(received.kind, 'file');

    // The ACK reaching alice closes her measurement.
    now = now.add(const Duration(seconds: 4));
    await alice.transfers.onDelivered(rec.messageId);
    final sent = (await alice.stats.recent()).single;
    expect(sent.outgoing, isTrue);
    expect(sent.bytes, data.length);
    expect(sent.elapsedMs, greaterThanOrEqualTo(4000));
    expect(sent.extraChunks, 0);

    // Kept on disk across restarts.
    final reopened = TransferStatsLog(alice.stats.file);
    expect((await reopened.recent()).single.toJson(), sent.toJson());
    expect((await reopened.csv()).split('\n').first, TransferStat.csvHeader);
  });

  test('relay cannot read chunks it forwards', () async {
    final data = randomFile(4096);
    final seenByBob = <MeshPacket>[];
    bob.node.inbox.listen(seenByBob.add); // only packets for bob land here
    await alice.sendFile(carol, data);
    await runUntilComplete(carol);
    expect(carol.completed, hasLength(1));
    expect(seenByBob.where((p) => p.type == PacketType.chunk), isEmpty);
  });

  test('chunk requests from a stranger are ignored', () async {
    // bob is not the recipient, so he cannot pull alice's file.
    bob.knows(alice);
    alice.knows(bob);
    final data = randomFile(8192);
    final rec = await alice.sendFile(carol, data);
    await runUntilComplete(carol);
    final req = await bob.chat.buildChunkRequest(
      recipientIdHex: alice.id,
      recipientPublicKey: alice.crypto.myPublicKey,
      transferIdHex: rec.transferId,
      ranges: const [(0, 4)],
    );
    final before = alice.transport.framesSent;
    await bob.node.send(req);
    await settle();
    await settle();
    expect(alice.transport.framesSent, before, reason: 'alice resent chunks');
  });
}
