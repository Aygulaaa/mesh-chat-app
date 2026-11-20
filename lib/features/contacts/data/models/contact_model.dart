import 'dart:typed_data';

import '../../domain/entities/contact.dart';

/// Maps between the [Contact] entity and a SQLite row. Keeping this out of
/// the entity means the domain does not know about the database.
abstract final class ContactModel {
  static Contact fromRow(Map<String, Object?> row) => Contact(
        id: row['id']! as String,
        publicKey: Uint8List.fromList(row['public_key']! as List<int>),
        displayName: row['display_name']! as String,
        isVerified: (row['verified']! as int) == 1,
        lastSeen: row['last_seen'] == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(row['last_seen']! as int),
      );

  static Map<String, Object?> toRow(Contact c, {DateTime? createdAt}) => {
        'id': c.id,
        'public_key': c.publicKey,
        'display_name': c.displayName,
        'verified': c.isVerified ? 1 : 0,
        'last_seen': c.lastSeen?.millisecondsSinceEpoch,
        'created_at': (createdAt ?? DateTime.now()).millisecondsSinceEpoch,
      };
}
