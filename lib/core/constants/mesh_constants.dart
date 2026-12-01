/// Tunable constants for the mesh network.
///
/// Everything that controls radio usage, routing and timing lives here so it
/// can be tuned in one place.
abstract final class MeshConstants {
  // ---------------------------------------------------------------------------
  // BLE GATT layout. Every phone exposes this service as a peripheral and
  // scans for it as a central. Change the UUIDs if you fork the app so your
  // mesh does not mix with other installs.
  // ---------------------------------------------------------------------------
  static const String serviceUuid = '7b5e0001-3c1a-4d8e-9f2a-6d1b2c3e4f50';

  /// Single characteristic used in both directions:
  ///  * central -> peripheral : GATT write
  ///  * peripheral -> central : GATT indication
  static const String dataCharacteristicUuid =
      '7b5e0002-3c1a-4d8e-9f2a-6d1b2c3e4f50';

  // ---------------------------------------------------------------------------
  // Protocol
  // ---------------------------------------------------------------------------
  static const int protocolVersion = 1;

  /// Max number of hops a packet may travel. Each relay decrements it.
  static const int defaultTtl = 7;

  /// Announcements only need to reach the neighbourhood.
  static const int announceTtl = 4;

  /// Length of a node id in bytes (truncated SHA-256 of the public key).
  static const int nodeIdLength = 8;

  /// Packets older than this are dropped on receipt (protects against
  /// replaying very old traffic and bounds store-and-forward).
  static const Duration packetMaxAge = Duration(hours: 24);

  /// Upper bound for one mesh packet. A packet may be split into at most 255
  /// fragments; at the minimum BLE MTU (20 B payload, 15 B usable per
  /// fragment) that is 3825 bytes, so stay below it.
  static const int maxPacketBytes = 3800;

  /// Max characters in one chat message.
  static const int maxMessageChars = 2000;

  // ---------------------------------------------------------------------------
  // File transfer (photos, voice, video, files)
  // ---------------------------------------------------------------------------
  /// Plaintext bytes per chunk packet. ~2.1 KB on the wire: 5 BLE writes at a
  /// negotiated MTU, still valid at the minimum MTU.
  static const int chunkSize = 2048;

  /// Largest attachment. BLE moves roughly 10–20 KB/s per hop, so 5 MB is
  /// already several minutes on a multi-hop path.
  static const int maxAttachmentBytes = 5 * 1024 * 1024;

  static const Duration maxVoiceDuration = Duration(minutes: 3);
  static const Duration maxVideoDuration = Duration(seconds: 60);

  /// Receiver asks for missing chunks when nothing arrived for this long.
  static const Duration transferStallTimeout = Duration(seconds: 6);
  static const Duration transferMaxBackoff = Duration(seconds: 60);

  /// Max chunks asked for / resent per request (keeps the radio shared).
  static const int maxChunksPerRequest = 256;

  /// Thumbnail embedded in the manifest (keeps the manifest one packet).
  static const int maxThumbnailBytes = 2200;

  // ---------------------------------------------------------------------------
  // Routing / caching
  // ---------------------------------------------------------------------------
  /// How long a packet id is remembered to suppress duplicates.
  static const Duration seenCacheTtl = Duration(hours: 1);
  static const int seenCacheMaxEntries = 20000;

  /// Store-carry-forward buffer: packets for other people that this phone
  /// keeps and hands to every new neighbour it meets.
  static const Duration relayBufferTtl = Duration(minutes: 30);
  static const int relayBufferMaxEntries = 4000;
  static const int relayBufferMaxBytes = 6 * 1024 * 1024;

  /// A learned route ("node X is reachable via link L") is trusted this long.
  static const Duration routeTtl = Duration(minutes: 2);

  /// Relay other people's AI traffic (capability ads, encrypted questions
  /// and answers) even when this phone's own AI is off. Needed for
  /// multi-hop distributed inference; the payloads are encrypted end to end.
  static const bool relayAiTraffic = true;

  // ---------------------------------------------------------------------------
  // Timing
  // ---------------------------------------------------------------------------
  static const Duration announceInterval = Duration(seconds: 45);

  /// Announces only serve discovery of people further away (direct
  /// neighbours get one the moment they connect), so in the background they
  /// are sent less often.
  static const Duration backgroundAnnounceInterval = Duration(minutes: 3);
  static const Duration outboxRetryInterval = Duration(seconds: 20);
  static const Duration reassemblyTimeout = Duration(seconds: 30);

  /// Restart the BLE scan periodically (Android silently degrades
  /// very long scans).
  static const Duration scanRestartInterval = Duration(minutes: 4);

  /// Pause between consecutive indications to the same central. Android and
  /// iOS GATT servers drop indications if they are pushed faster than the
  /// connection interval.
  static const Duration indicationPacing = Duration(milliseconds: 40);

  /// Max simultaneous outgoing BLE connections (Android supports ~7 total).
  static const int maxCentralConnections = 5;

  /// After a failed connection attempt, wait before retrying that device.
  static const Duration connectBackoff = Duration(seconds: 15);
}
