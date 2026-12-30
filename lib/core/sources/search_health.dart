import 'dart:collection';

/// Tracks consecutive search failures and applies an in-memory cooldown.
class SearchHealth {
  SearchHealth({DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  static const int maxKeys = 256;

  static const Duration _shortPause = Duration(minutes: 30);
  static const Duration _longPause = Duration(hours: 24);
  static const Duration _weekPause = Duration(days: 7);

  final DateTime Function() _clock;
  final LinkedHashMap<String, _SearchHealthEntry> _entries = LinkedHashMap();

  /// Records one result for [key], clearing its failure streak on success.
  void record(String key, bool success) {
    final entry = _entryFor(key);
    if (success) {
      entry.failures = 0;
      entry.pausedUntil = null;
      return;
    }

    entry.failures++;
    final pause = switch (entry.failures) {
      >= 10 => _weekPause,
      >= 5 => _longPause,
      >= 3 => _shortPause,
      _ => null,
    };
    if (pause != null) entry.pausedUntil = _clock().add(pause);
  }

  /// Returns whether [key] is still inside its cooldown.
  bool paused(String key) {
    final entry = _touch(key);
    if (entry == null) return false;
    final until = entry.pausedUntil;
    return until != null && _clock().isBefore(until);
  }

  /// Returns the consecutive failure count for [key], or zero if unknown.
  int penalty(String key) => _touch(key)?.failures ?? 0;

  _SearchHealthEntry _entryFor(String key) {
    final existing = _touch(key);
    if (existing != null) return existing;

    if (_entries.length >= maxKeys) _entries.remove(_entries.keys.first);
    final entry = _SearchHealthEntry();
    _entries[key] = entry;
    return entry;
  }

  _SearchHealthEntry? _touch(String key) {
    final entry = _entries.remove(key);
    if (entry != null) _entries[key] = entry;
    return entry;
  }
}

class _SearchHealthEntry {
  int failures = 0;
  DateTime? pausedUntil;
}
