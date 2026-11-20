import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mesh_chat_app/core/crypto/crypto_service.dart';

Future<CryptoService> newUser() async {
  final c = CryptoService();
  c.useIdentity(await c.generateIdentityKeys());
  return c;
}

void main() {
  final aad = Uint8List.fromList(utf8.encode('header'));

  test('only the two people in a pair can read the message', () async {
    final alice = await newUser();
    final bob = await newUser();
    final eve = await newUser();

    final box = await alice.encryptFor(
      peerPublicKey: bob.myPublicKey,
      plainText: Uint8List.fromList(utf8.encode('hi bob')),
      associatedData: aad,
    );

    final forBob = await bob.decryptFrom(
      peerPublicKey: alice.myPublicKey,
      box: box,
      associatedData: aad,
    );
    expect(utf8.decode(forBob!), 'hi bob');

    final forEve = await eve.decryptFrom(
      peerPublicKey: alice.myPublicKey,
      box: box,
      associatedData: aad,
    );
    expect(forEve, isNull);
  });

  test('tampering with the header (associated data) is detected', () async {
    final alice = await newUser();
    final bob = await newUser();
    final box = await alice.encryptFor(
      peerPublicKey: bob.myPublicKey,
      plainText: Uint8List.fromList([1, 2, 3]),
      associatedData: aad,
    );
    final result = await bob.decryptFrom(
      peerPublicKey: alice.myPublicKey,
      box: box,
      associatedData: Uint8List.fromList(utf8.encode('HEADER')),
    );
    expect(result, isNull);
  });

  test('node id is bound to the public key', () async {
    final alice = await newUser();
    final bob = await newUser();
    expect(alice.publicKeyMatchesNodeId(alice.myPublicKey, alice.myNodeId),
        isTrue);
    expect(alice.publicKeyMatchesNodeId(bob.myPublicKey, alice.myNodeId),
        isFalse);
    expect(alice.myNodeId.length, 8);
  });

  test('sealed box survives a byte round trip', () async {
    final alice = await newUser();
    final bob = await newUser();
    final box = await alice.encryptFor(
      peerPublicKey: bob.myPublicKey,
      plainText: Uint8List.fromList(utf8.encode('round trip')),
      associatedData: aad,
    );
    final parsed = SealedBox.fromBytes(box.toBytes());
    final clear = await bob.decryptFrom(
      peerPublicKey: alice.myPublicKey,
      box: parsed,
      associatedData: aad,
    );
    expect(utf8.decode(clear!), 'round trip');
  });
}
