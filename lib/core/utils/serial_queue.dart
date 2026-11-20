/// Runs async tasks one after another, in the order they were added.
///
/// Used wherever operations must not overlap: BLE writes (stacks fail if a
/// second write starts before the first finished) and per-file chunk writes.
class SerialQueue {
  Future<void> _tail = Future.value();

  Future<T> run<T>(Future<T> Function() task) {
    final result = _tail.then((_) => task());
    _tail = result.then((_) {}, onError: (_) {});
    return result;
  }
}
