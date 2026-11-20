import 'dart:typed_data';

import '../../../../core/utils/result.dart';
import '../entities/contact.dart';

abstract interface class ContactRepository {
  /// All known contacts, most recently seen first. Updates live as announces
  /// arrive over the mesh.
  Stream<List<Contact>> watchContacts();

  Future<Result<Contact>> getContact(String id);

  /// Adds / verifies a contact from the text inside their QR code.
  Future<Result<Contact>> addFromContactCard(String rawCard);

  /// Trust-on-first-use: remembers the key of someone who messaged us.
  /// Fails with `KeyMismatchFailure` if it contradicts a pinned key.
  Future<Result<Contact>> rememberPeer({
    required String id,
    required Uint8List publicKey,
  });
}
