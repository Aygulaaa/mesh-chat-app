import 'dart:convert';
import 'dart:typed_data';

import 'package:equatable/equatable.dart';

/// What is inside the QR code a user shows to someone they meet in person.
///
/// Format: `meshchat://contact?v=1&id=<hex>&pk=<base64url>&n=<name>`
///
/// Scanning it gives the scanner the *real* public key, obtained out of band.
/// That is what upgrades a contact from "discovered" (trust on first use)
/// to "verified": no relay in the mesh could have tampered with it.
class ContactCard extends Equatable {
  const ContactCard({
    required this.nodeIdHex,
    required this.publicKey,
    required this.displayName,
  });

  static const _scheme = 'meshchat';
  static const _host = 'contact';
  static const _version = '1';

  final String nodeIdHex;
  final Uint8List publicKey;
  final String displayName;

  String encode() => Uri(
        scheme: _scheme,
        host: _host,
        queryParameters: {
          'v': _version,
          'id': nodeIdHex,
          'pk': base64Url.encode(publicKey),
          'n': displayName,
        },
      ).toString();

  /// Returns `null` if [raw] is not a valid contact card.
  static ContactCard? tryParse(String raw) {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null || uri.scheme != _scheme || uri.host != _host) return null;
    final q = uri.queryParameters;
    if (q['v'] != _version) return null;
    final id = q['id'];
    final pk = q['pk'];
    if (id == null || pk == null) return null;
    try {
      final key = base64Url.decode(base64Url.normalize(pk));
      if (key.length != 32) return null;
      return ContactCard(
        nodeIdHex: id.toLowerCase(),
        publicKey: Uint8List.fromList(key),
        displayName: (q['n'] ?? '').trim(),
      );
    } on FormatException {
      return null;
    }
  }

  @override
  List<Object?> get props => [nodeIdHex, base64Url.encode(publicKey), displayName];
}
