import 'package:flutter_test/flutter_test.dart';
import 'package:mesh_chat_app/core/crypto/crypto_service.dart';
import 'package:mesh_chat_app/core/mesh/mesh_node.dart';
import 'package:mesh_chat_app/core/mesh/protocol/mesh_packet.dart';
import 'package:mesh_chat_app/core/mesh/protocol/message_content.dart';
import 'package:mesh_chat_app/core/mesh/protocol/packet_payloads.dart';
import 'package:mesh_chat_app/core/utils/bytes.dart';
import 'package:mesh_chat_app/features/chat/data/datasources/chat_mesh_data_source.dart';

import '../../helpers/fake_network.dart';

/// One simulated phone: real crypto + real MeshNode on a fake radio.
class Phone {
  Phone._(this.name, this.crypto, this.transport, this.node, this.chat);

  final String name;
  final CryptoService crypto;
  final FakeTransport transport;
  final MeshNode node;
  final ChatMeshDataSource chat;
  final List<MeshPacket> inbox = [];

  String get id => bytesToHex(crypto.myNodeId);

  static Future<Phone> create(String name, FakeRadio radio) async {
    final crypto = CryptoService();
    crypto.useIdentity(await crypto.generateIdentityKeys());
    final transport = FakeTransport(name, radio);
    final node = MeshNode(transport: transport);
    final phone = Phone._(
      name,
      crypto,
      transport,
      node,
      ChatMeshDataSource(node: node, crypto: crypto),
    );
    node.inbox.listen(phone.inbox.add);
    await node.start(
      localNodeId: crypto.myNodeId,
      announcePayload: AnnouncePayload(
        publicKey: crypto.myPublicKey,
        displayName: name,
      ).encode(),
    );
    return phone;
  }

  List<MeshPacket> get messages =>
      inbox.where((p) => p.type == PacketType.message).toList();

  List<MeshPacket> get receipts =>
      inbox.where((p) => p.type == PacketType.read).toList();
}

void main() {
  late FakeRadio radio;
  late Phone alice, bob, carol;

  setUp(() async {
    radio = FakeRadio(); // 20-byte MTU: every message is fragmented
    alice = await Phone.create('alice', radio);
    bob = await Phone.create('bob', radio);
    carol = await Phone.create('carol', radio);
  });

  tearDown(() async {
    for (final p in [alice, bob, carol]) {
      await p.node.stop();
    }
  });

  test('message hops A → B → C when A and C are out of range', () async {
    // alice ── bob ── carol   (alice and carol cannot hear each other)
    radio.link(alice.transport, bob.transport);
    radio.link(bob.transport, carol.transport);
    await settle();

    final packet = await alice.chat.buildMessage(
      recipientIdHex: carol.id,
      recipientPublicKey: carol.crypto.myPublicKey,
      content: const TextContent('Hello Carol, this went through Bob!'),
    );
    await alice.node.send(packet);
    await settle();

    // Carol got it exactly once and can decrypt it.
    expect(carol.messages, hasLength(1));
    final opened = await carol.chat.openMessage(carol.messages.single);
    expect((opened?.content as TextContent?)?.text, 'Hello Carol, this went through Bob!');

    // Bob relayed it but it was not for him, and he cannot read it.
    expect(bob.messages, isEmpty);
    expect(await bob.chat.openMessage(packet), isNull);

    // Hop count shows it really went through a relay.
    expect(carol.messages.single.hops, 1);
  });

  test('encrypted ACK travels back C → B → A', () async {
    radio.link(alice.transport, bob.transport);
    radio.link(bob.transport, carol.transport);
    await settle();

    final msg = await alice.chat.buildMessage(
      recipientIdHex: carol.id,
      recipientPublicKey: carol.crypto.myPublicKey,
      content: const TextContent('ping'),
    );
    await alice.node.send(msg);
    await settle();

    final received = carol.messages.single;
    final ack = await carol.chat.buildAck(
      messageIdHex: received.packetIdHex,
      recipientIdHex: alice.id,
      recipientPublicKey: alice.crypto.myPublicKey,
    );
    await carol.node.send(ack);
    await settle();

    final acks = alice.inbox.where((p) => p.type == PacketType.ack).toList();
    expect(acks, hasLength(1));
    expect(
      await alice.chat.openAck(acks.single, carol.crypto.myPublicKey),
      msg.packetIdHex,
    );
  });

  test('flooding in a loop delivers once and terminates', () async {
    // Triangle: every packet can circulate; the seen-cache must stop it.
    radio.link(alice.transport, bob.transport);
    radio.link(bob.transport, carol.transport);
    radio.link(carol.transport, alice.transport);
    await settle();

    final msg = await alice.chat.buildMessage(
      recipientIdHex: carol.id,
      recipientPublicKey: carol.crypto.myPublicKey,
      content: const TextContent('loop test'),
    );
    await alice.node.send(msg);
    await settle();
    expect(carol.messages, hasLength(1));
  });

  test('store-carry-forward: Bob carries the message to Carol later',
      () async {
    // Step 1: alice ── bob     carol is far away.
    radio.link(alice.transport, bob.transport);
    await settle();

    final msg = await alice.chat.buildMessage(
      recipientIdHex: carol.id,
      recipientPublicKey: carol.crypto.myPublicKey,
      content: const TextContent('deliver when you can'),
    );
    await alice.node.send(msg);
    await settle();
    expect(carol.messages, isEmpty);

    // Step 2: Bob walks away from Alice and meets Carol.
    radio.unlink(alice.transport, bob.transport);
    radio.link(bob.transport, carol.transport);
    await settle();

    expect(carol.messages, hasLength(1));
    final opened = await carol.chat.openMessage(carol.messages.single);
    expect((opened?.content as TextContent?)?.text, 'deliver when you can');
  });

  test('announces let everyone learn names and keys', () async {
    radio.link(alice.transport, bob.transport);
    radio.link(bob.transport, carol.transport);
    await settle();

    final announces = carol.inbox
        .where((p) => p.type == PacketType.announce)
        .map((p) => AnnouncePayload.decode(p.payload)!.displayName)
        .toSet();
    expect(announces, containsAll(['alice', 'bob']));
  });

  test('retransmission of a delivered message is passed up for re-ACK',
      () async {
    radio.link(alice.transport, bob.transport);
    await settle();
    final msg = await alice.chat.buildMessage(
      recipientIdHex: bob.id,
      recipientPublicKey: bob.crypto.myPublicKey,
      content: const TextContent('did you get this?'),
    );
    await alice.node.send(msg);
    await settle();
    await alice.node.resend(msg);
    await settle();
    // Same id twice: the chat layer de-duplicates, but can ACK again.
    expect(bob.messages, hasLength(2));
    expect(bob.messages.map((p) => p.packetIdHex).toSet(), hasLength(1));
  });

  test('sticker travels as a tiny id, not an image', () async {
    radio.link(alice.transport, bob.transport);
    radio.link(bob.transport, carol.transport);
    await settle();
    final msg = await alice.chat.buildMessage(
      recipientIdHex: carol.id,
      recipientPublicKey: carol.crypto.myPublicKey,
      content: const StickerContent(
        packId: 'animals',
        stickerId: 'panda',
        emoji: '🐼',
      ),
    );
    expect(msg.payload.length, lessThan(120)); // whole encrypted payload
    await alice.node.send(msg);
    await settle();
    final opened = await carol.chat.openMessage(carol.messages.single);
    final sticker = opened!.content as StickerContent;
    expect(sticker.stickerId, 'panda');
    expect(sticker.emoji, '🐼');
  });

  group('read receipts', () {
    test('hop back to the sender and name exactly the read messages',
        () async {
      radio.link(alice.transport, bob.transport);
      radio.link(bob.transport, carol.transport);
      await settle();

      // Alice sent Carol two messages; Carol reads them.
      final ids = [for (var i = 0; i < 2; i++) bytesToHex(randomBytes(16))];
      final receipt = await carol.chat.buildReadReceipt(
        messageIdsHex: ids,
        recipientIdHex: alice.id,
        recipientPublicKey: alice.crypto.myPublicKey,
      );
      await carol.node.send(receipt);
      await settle();

      expect(alice.receipts, hasLength(1));
      final opened = await alice.chat
          .openReadReceipt(alice.receipts.single, carol.crypto.myPublicKey);
      expect(opened, ids);
      // Bob relayed it but it was not addressed to him.
      expect(bob.receipts, isEmpty);
    });

    test('cannot be forged by a relay', () async {
      radio.link(alice.transport, bob.transport);
      await settle();
      // Bob pretends Carol read Alice's message: the AES-GCM tag is bound
      // to the Bob↔Alice key, so opening it as Carol's fails.
      final fake = await bob.chat.buildReadReceipt(
        messageIdsHex: [bytesToHex(randomBytes(16))],
        recipientIdHex: alice.id,
        recipientPublicKey: alice.crypto.myPublicKey,
      );
      await bob.node.send(fake);
      await settle();
      expect(
        await alice.chat
            .openReadReceipt(alice.receipts.single, carol.crypto.myPublicKey),
        isNull,
      );
    });

    test('retransmission is passed up for re-ACK', () async {
      radio.link(alice.transport, bob.transport);
      await settle();
      final receipt = await bob.chat.buildReadReceipt(
        messageIdsHex: [bytesToHex(randomBytes(16))],
        recipientIdHex: alice.id,
        recipientPublicKey: alice.crypto.myPublicKey,
      );
      await bob.node.send(receipt);
      await settle();
      await bob.node.resend(receipt);
      await settle();
      expect(alice.receipts, hasLength(2));
      expect(alice.receipts.map((p) => p.packetIdHex).toSet(), hasLength(1));
    });

    test('a full batch of ids fits in one mesh packet', () async {
      final receipt = await alice.chat.buildReadReceipt(
        messageIdsHex: [
          for (var i = 0; i < ReadReceiptPlaintext.maxIds; i++)
            bytesToHex(randomBytes(16)),
        ],
        recipientIdHex: bob.id,
        recipientPublicKey: bob.crypto.myPublicKey,
      );
      expect(receipt.encode().length, lessThan(3800));
    });
  });
}
