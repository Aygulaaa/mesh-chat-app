import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../constants/mesh_constants.dart';
import '../../utils/bytes.dart';
import 'ble/raw_link.dart';
import 'mesh_transport.dart';

/// Turns raw BLE connections into identified mesh links. Pure Dart (no
/// plugins), so it is unit tested with fake radios.
///
/// Wire format (first byte = kind):
/// ```
/// 0x01 HELLO : version(1) || nodeId(8) || flags(1)
/// 0x02 DATA  : upper-layer frame
/// ```
/// HELLO flag bit 0 = "I already have your HELLO".
///
/// ### Handshake
/// Both sides send HELLO when a raw link opens. A link is usable once the
/// peer's HELLO arrived. To survive a lost HELLO:
///  * a pending side re-sends HELLO (flag 0) every [helloRetry] until
///    [helloTimeout];
///  * a side that is already up answers a flag-0 HELLO with a flag-1 HELLO,
///    because the peer evidently has not seen ours. Flag-1 HELLOs are never
///    answered, so two up sides cannot ping-pong.
///
/// ### Duplicate links
/// With every phone being central *and* peripheral, A may connect to B while
/// B connects to A. Both sides keep the link whose **central has the lower
/// node id** — they agree without extra messages. The other link becomes a
/// standby (promoted if the kept one drops).
class LinkLayer {
  LinkLayer({
    required Stream<RawLinkEvent> rawEvents,
    required Future<void> Function(String linkId, Uint8List bytes) rawSend,
    required int Function(String linkId) rawMaxPayload,
    required void Function(String linkId, Duration backoff) disconnectCentral,
    required String? Function(String linkId) remoteIdOf,
    this.helloRetry = const Duration(milliseconds: 1500),
    this.helloTimeout = const Duration(seconds: 12),
  })  : _rawSend = rawSend,
        _rawMaxPayload = rawMaxPayload,
        _disconnectCentral = disconnectCentral,
        _remoteIdOf = remoteIdOf {
    rawEvents.listen(_onRaw);
  }

  static const int kindHello = 0x01;
  static const int kindData = 0x02;
  static const Duration duplicateBackoff = Duration(minutes: 2);

  final Duration helloRetry;
  final Duration helloTimeout;
  final Future<void> Function(String, Uint8List) _rawSend;
  final int Function(String) _rawMaxPayload;
  final void Function(String, Duration) _disconnectCentral;
  final String? Function(String) _remoteIdOf;

  final _linkEvents = StreamController<LinkEvent>.broadcast();
  final _frames = StreamController<LinkFrame>.broadcast();

  Uint8List? _localId;
  String _localHex = '';

  /// Raw links waiting for the peer's HELLO, with their retry timers.
  final Map<String, LinkRole> _pending = {};
  final Map<String, Timer> _retryTimers = {};
  final Map<String, DateTime> _pendingSince = {};

  /// HELLOs that arrived before the raw "connected" event.
  final Map<String, String> _earlyHello = {};

  /// Usable links: linkId → peer node id.
  final Map<String, String> _active = {};

  /// Duplicate links kept in reserve: linkId → peer node id.
  final Map<String, String> _standby = {};

  /// Which node sits behind a BLE address we connected to.
  final Map<String, String> _remoteIdToNode = {};

  final Map<String, DateTime> _lastHelloReply = {};

  Stream<LinkEvent> get linkEvents => _linkEvents.stream;
  Stream<LinkFrame> get frames => _frames.stream;
  Map<String, String> get activeLinks => Map.unmodifiable(_active);

  void setLocalId(Uint8List id) {
    _localId = id;
    _localHex = bytesToHex(id);
  }

  /// Veto for the central: don't dial a device whose node is already linked.
  bool shouldConnect(String remoteId) {
    final node = _remoteIdToNode[remoteId];
    return node == null || !_active.containsValue(node);
  }

  int maxFrameSize(String linkId) => _rawMaxPayload(linkId) - 1;

  Future<void> send(String linkId, Uint8List frame) {
    final out = Uint8List(frame.length + 1)
      ..[0] = kindData
      ..setRange(1, frame.length + 1, frame);
    return _rawSend(linkId, out);
  }

  /// Everything goes down (radio switched off).
  void reset() {
    for (final id in _active.keys.toList()) {
      _active.remove(id);
      _linkEvents.add(LinkDown(id));
    }
    for (final t in _retryTimers.values) {
      t.cancel();
    }
    _retryTimers.clear();
    _pending.clear();
    _pendingSince.clear();
    _standby.clear();
    _earlyHello.clear();
  }

  // ---------------------------------------------------------------------------

  void _onRaw(RawLinkEvent e) {
    switch (e) {
      case RawLinkConnected(:final linkId, :final role):
        _onConnected(linkId, role);
      case RawLinkData(:final linkId, :final bytes):
        _onData(linkId, bytes);
      case RawLinkDisconnected(:final linkId):
        _onDisconnected(linkId);
    }
  }

  void _onConnected(String linkId, LinkRole role) {
    if (_localId == null) return;
    _pending[linkId] = role;
    _pendingSince[linkId] = DateTime.now();
    _sendHello(linkId);
    _retryTimers[linkId]?.cancel();
    _retryTimers[linkId] = Timer.periodic(helloRetry, (t) {
      if (!_pending.containsKey(linkId)) {
        t.cancel();
        return;
      }
      final since = _pendingSince[linkId]!;
      if (DateTime.now().difference(since) >= helloTimeout) {
        t.cancel();
        _retryTimers.remove(linkId);
        _pending.remove(linkId);
        _pendingSince.remove(linkId);
        debugPrint('[link] $linkId: no HELLO, giving up');
        if (role == LinkRole.central) {
          _disconnectCentral(linkId, MeshConstants.connectBackoff);
        }
        return;
      }
      _sendHello(linkId);
    });
    final early = _earlyHello.remove(linkId);
    if (early != null) _onHello(linkId, early);
  }

  void _onData(String linkId, Uint8List bytes) {
    if (bytes.isEmpty) return;
    switch (bytes[0]) {
      case kindHello:
        const idEnd = 2 + MeshConstants.nodeIdLength;
        if (bytes.length < idEnd) return;
        if (bytes[1] != MeshConstants.protocolVersion) return;
        final node = bytesToHex(bytes.sublist(2, idEnd));
        final peerHasOurs = bytes.length > idEnd && (bytes[idEnd] & 1) == 1;
        if (_pending.containsKey(linkId)) {
          _onHello(linkId, node);
          // The peer may have missed our HELLO: confirm right away.
          if (!peerHasOurs) _sendHello(linkId, haveYours: true);
        } else if (_active.containsKey(linkId) ||
            _standby.containsKey(linkId)) {
          // The peer is still waiting for our HELLO: answer (rate limited).
          final now = DateTime.now();
          final last = _lastHelloReply[linkId];
          if (!peerHasOurs &&
              (last == null ||
                  now.difference(last) > const Duration(milliseconds: 500))) {
            _lastHelloReply[linkId] = now;
            _sendHello(linkId, haveYours: true);
          }
        } else {
          _earlyHello[linkId] = node;
        }
      case kindData:
        if (_active.containsKey(linkId)) {
          _frames.add(LinkFrame(linkId, Uint8List.sublistView(bytes, 1)));
        }
    }
  }

  void _onHello(String linkId, String peerHex) {
    final role = _pending.remove(linkId);
    _pendingSince.remove(linkId);
    _retryTimers.remove(linkId)?.cancel();
    if (role == null || peerHex == _localHex) return;

    if (role == LinkRole.central) {
      final remote = _remoteIdOf(linkId);
      if (remote != null) _remoteIdToNode[remote] = peerHex;
    }

    final existing = _active.entries
        .where((e) => e.value == peerHex)
        .map((e) => e.key)
        .firstOrNull;
    if (existing != null) {
      final preferred = compareBytes(_localId!, hexToBytes(peerHex)) < 0
          ? LinkRole.central
          : LinkRole.peripheral;
      if (role == preferred) {
        _active.remove(existing);
        _linkEvents.add(LinkDown(existing));
        _demote(existing, peerHex);
      } else {
        _demote(linkId, peerHex);
        return;
      }
    }
    _active[linkId] = peerHex;
    _linkEvents.add(LinkUp(linkId, peerNodeIdHex: peerHex));
  }

  void _demote(String linkId, String peerHex) {
    if (linkId.startsWith('c:')) {
      _disconnectCentral(linkId, duplicateBackoff);
    } else {
      // A GATT server cannot kick a central; the peer drops it by the same
      // rule. Keep it as a standby meanwhile.
      _standby[linkId] = peerHex;
    }
  }

  void _onDisconnected(String linkId) {
    _pending.remove(linkId);
    _pendingSince.remove(linkId);
    _retryTimers.remove(linkId)?.cancel();
    _earlyHello.remove(linkId);
    _standby.remove(linkId);
    _lastHelloReply.remove(linkId);
    final peer = _active.remove(linkId);
    if (peer == null) return;
    _linkEvents.add(LinkDown(linkId));

    final standby = _standby.entries
        .where((e) => e.value == peer)
        .map((e) => e.key)
        .firstOrNull;
    if (standby != null) {
      _standby.remove(standby);
      _active[standby] = peer;
      _linkEvents.add(LinkUp(standby, peerNodeIdHex: peer));
    }
  }

  void _sendHello(String linkId, {bool haveYours = false}) {
    final id = _localId;
    if (id == null) return;
    const idEnd = 2 + MeshConstants.nodeIdLength;
    final hello = Uint8List(idEnd + 1)
      ..[0] = kindHello
      ..[1] = MeshConstants.protocolVersion
      ..setRange(2, idEnd, id)
      ..[idEnd] = haveYours ? 1 : 0;
    _rawSend(linkId, hello).catchError((Object e) {
      debugPrint('[link] HELLO to $linkId failed: $e');
    });
  }
}
