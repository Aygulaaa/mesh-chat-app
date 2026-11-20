import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../../core/contact_card/contact_card.dart';
import '../../../../core/crypto/crypto_service.dart';
import '../../../../core/error/failures.dart';
import '../../../../core/utils/bytes.dart';
import '../../../../core/utils/result.dart';
import '../../domain/entities/contact.dart';
import '../../domain/repositories/contact_repository.dart';
import '../datasources/contact_local_data_source.dart';
import '../datasources/peer_discovery_data_source.dart';

class ContactRepositoryImpl implements ContactRepository {
  ContactRepositoryImpl({
    required ContactLocalDataSource local,
    required PeerDiscoveryDataSource discovery,
    required CryptoService crypto,
  })  : _local = local,
        _crypto = crypto {
    // Every verified announce refreshes the contact's name and last-seen.
    _sub = discovery.discoveredPeers.listen(
      _onPeerDiscovered,
      onError: (Object e) => debugPrint('[contacts] discovery error: $e'),
    );
  }

  final ContactLocalDataSource _local;
  final CryptoService _crypto;
  late final StreamSubscription<DiscoveredPeer> _sub;

  Future<void> dispose() => _sub.cancel();

  Future<void> _onPeerDiscovered(DiscoveredPeer peer) async {
    try {
      final existing = await _local.getById(peer.nodeIdHex);
      if (existing != null && !bytesEqual(existing.publicKey, peer.publicKey)) {
        return; // never let a broadcast overwrite a pinned key
      }
      final name = peer.displayName.isEmpty
          ? _fallbackName(peer.nodeIdHex)
          : peer.displayName;
      await _local.upsert(
        (existing ??
                Contact(
                  id: peer.nodeIdHex,
                  publicKey: peer.publicKey,
                  displayName: name,
                  isVerified: false,
                ))
            .copyWith(
          // A verified contact keeps the name from their QR code.
          displayName: existing?.isVerified == true ? null : name,
          lastSeen: DateTime.now(),
        ),
      );
    } catch (e) {
      debugPrint('[contacts] could not store peer: $e');
    }
  }

  @override
  Stream<List<Contact>> watchContacts() => _local.watchAll();

  @override
  Future<Result<Contact>> getContact(String id) async {
    try {
      final c = await _local.getById(id);
      return c == null
          ? Result.err(NotFoundFailure('Unknown contact $id'))
          : Result.ok(c);
    } catch (e) {
      return Result.err(StorageFailure('$e'));
    }
  }

  @override
  Future<Result<Contact>> addFromContactCard(String rawCard) async {
    final card = ContactCard.tryParse(rawCard);
    if (card == null) {
      return const Result.err(ValidationFailure('Not a Mesh Chat QR code'));
    }
    if (!_crypto.publicKeyMatchesNodeId(
        card.publicKey, hexToBytes(card.nodeIdHex))) {
      return const Result.err(
        ValidationFailure('QR code is corrupted (id does not match key)'),
      );
    }
    if (card.nodeIdHex == bytesToHex(_crypto.myNodeId)) {
      return const Result.err(ValidationFailure('That is your own QR code'));
    }
    try {
      final existing = await _local.getById(card.nodeIdHex);
      final contact = Contact(
        id: card.nodeIdHex,
        publicKey: card.publicKey,
        displayName: card.displayName.isEmpty
            ? (existing?.displayName ?? _fallbackName(card.nodeIdHex))
            : card.displayName,
        isVerified: true,
        lastSeen: existing?.lastSeen,
      );
      await _local.upsert(contact);
      return Result.ok(contact);
    } catch (e) {
      return Result.err(StorageFailure('$e'));
    }
  }

  @override
  Future<Result<Contact>> rememberPeer({
    required String id,
    required Uint8List publicKey,
  }) async {
    try {
      final existing = await _local.getById(id);
      if (existing != null) {
        if (!bytesEqual(existing.publicKey, publicKey)) {
          return Result.err(KeyMismatchFailure('Key for $id changed'));
        }
        return Result.ok(existing);
      }
      final contact = Contact(
        id: id,
        publicKey: publicKey,
        displayName: _fallbackName(id),
        isVerified: false,
        lastSeen: DateTime.now(),
      );
      await _local.upsert(contact);
      return Result.ok(contact);
    } catch (e) {
      return Result.err(StorageFailure('$e'));
    }
  }

  static String _fallbackName(String id) =>
      'Peer ${id.substring(0, 4).toUpperCase()}';
}
