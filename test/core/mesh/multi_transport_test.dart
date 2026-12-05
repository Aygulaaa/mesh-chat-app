import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mesh_chat_app/core/mesh/transport/mesh_transport.dart';
import 'package:mesh_chat_app/core/mesh/transport/multi_transport.dart';
import 'package:mesh_chat_app/core/power/power_profile.dart';

/// A radio the test drives by hand.
class _Radio implements MeshTransport, PowerAwareTransport {
  _Radio(this.name, this.mtu);

  final String name;
  final int mtu;
  bool fail = false;
  final sent = <(String, int)>[];
  PowerProfile? profile;

  final _links = StreamController<LinkEvent>.broadcast(sync: true);
  final _frames = StreamController<LinkFrame>.broadcast(sync: true);
  final _state = StreamController<TransportState>.broadcast(sync: true);

  @override
  TransportState currentState = TransportState.stopped;
  @override
  Stream<LinkEvent> get linkEvents => _links.stream;
  @override
  Stream<LinkFrame> get frames => _frames.stream;
  @override
  Stream<TransportState> get state => _state.stream;

  void up(String link, String node) => _links.add(LinkUp(link, peerNodeIdHex: node));
  void down(String link) => _links.add(LinkDown(link));
  void receive(String link, List<int> bytes) => _frames.add(LinkFrame(link, Uint8List.fromList(bytes)));
  void setState(TransportState s) {
    currentState = s;
    _state.add(s);
  }

  @override
  Future<void> start({required Uint8List localNodeId}) async => setState(TransportState.running);
  @override
  Future<void> stop() async => setState(TransportState.stopped);
  @override
  int maxFrameSize(String linkId) => mtu;
  @override
  String describeLink(String linkId) => name;
  @override
  void setPowerProfile(PowerProfile p) => profile = p;

  @override
  Future<void> send(String linkId, Uint8List frame) async {
    if (fail) throw StateError('$name down');
    sent.add((linkId, frame.length));
  }
}

void main() {
  const node = '00112233aabbccdd';
  late _Radio wifi, ble;
  late MultiTransport multi;
  late List<LinkEvent> events;

  setUp(() async {
    wifi = _Radio('Wi-Fi', 16384);
    ble = _Radio('BLE', 180);
    multi = MultiTransport([wifi, ble]);
    events = [];
    multi.linkEvents.listen(events.add);
    await multi.start(localNodeId: Uint8List(8));
  });

  final link = MultiTransport.linkIdForNode(node);

  test('one neighbour on two radios is one link, down only when both drop', () async {
    ble.up('p:AA', node);
    wifi.up('w:1', node);
    await pumpEventQueue();
    expect(events.map((e) => e.runtimeType), [LinkUp]);
    expect(multi.describeLink(link), 'Wi-Fi + BLE');

    wifi.down('w:1');
    await pumpEventQueue();
    expect(events, hasLength(1), reason: 'BLE still reaches the node');

    ble.down('p:AA');
    await pumpEventQueue();
    expect(events.last, isA<LinkDown>());
  });

  test('frames go over the fastest radio and fall back when it fails', () async {
    ble.up('p:AA', node);
    wifi.up('w:1', node);
    await pumpEventQueue();
    expect(multi.maxFrameSize(link), 16384);

    await multi.send(link, Uint8List(100));
    expect(wifi.sent, [('w:1', 100)]);
    expect(ble.sent, isEmpty);

    wifi.fail = true;
    await multi.send(link, Uint8List(100));
    expect(ble.sent, [('p:AA', 100)]);

    // Too big for BLE and Wi-Fi is failing: the caller gets an error and
    // the transfer layer's selective repeat resends it later.
    await expectLater(multi.send(link, Uint8List(4000)), throwsStateError);
  });

  test('frames from either radio arrive on the node link', () async {
    ble.up('p:AA', node);
    wifi.up('w:1', node);
    await pumpEventQueue();
    final got = <LinkFrame>[];
    multi.frames.listen(got.add);
    wifi.receive('w:1', [1]);
    ble.receive('p:AA', [2]);
    ble.receive('p:unknown', [3]);
    await pumpEventQueue();
    expect(got.map((f) => (f.linkId, f.bytes.single)), [(link, 1), (link, 2)]);
  });

  test('power profile reaches every radio', () {
    multi.setPowerProfile(PowerProfile.background);
    expect(wifi.profile, PowerProfile.background);
    expect(ble.profile, PowerProfile.background);
  });

  test('Bluetooth off is reported even while Wi-Fi runs', () async {
    final states = <TransportState>[];
    multi.state.listen(states.add);
    ble.setState(TransportState.bluetoothOff);
    await pumpEventQueue();
    expect(multi.currentState, TransportState.bluetoothOff);
    ble.setState(TransportState.running);
    await pumpEventQueue();
    expect(multi.currentState, TransportState.running);
  });
}
