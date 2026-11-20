import 'dart:collection';

/// Remembers packet ids that were already processed so that a flooded packet
/// is handled (and relayed) only once per node — otherwise floods would loop
/// forever. Bounded by both age and size.
class SeenCache {
  SeenCache({
    required this.ttl,
    required this.maxEntries,
    DateTime Function()? clock,
  }) : _now = clock ?? DateTime.now;

  final Duration ttl;
  final int maxEntries;
  final DateTime Function() _now;

  // Insertion-ordered, so the oldest entries are always first.
  final LinkedHashMap<String, DateTime> _entries = LinkedHashMap();

  /// Returns `true` if the id was new (and records it), `false` if seen.
  bool markIfNew(String id) {
    _evict();
    if (_entries.containsKey(id)) return false;
    _entries[id] = _now();
    return true;
  }

  bool contains(String id) {
    _evict();
    return _entries.containsKey(id);
  }

  int get length => _entries.length;

  void _evict() {
    final limit = _now().subtract(ttl);
    while (_entries.isNotEmpty &&
        (_entries.length > maxEntries ||
            _entries.values.first.isBefore(limit))) {
      _entries.remove(_entries.keys.first);
    }
  }
}
