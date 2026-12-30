import 'package:cupo_x/core/sources/search_health.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('failure thresholds apply escalating pauses that expire', () {
    var now = DateTime.utc(2026, 12, 30);
    final health = SearchHealth(clock: () => now);

    health.record('source', false);
    health.record('source', false);
    expect(health.penalty('source'), 2);
    expect(health.paused('source'), isFalse);

    health.record('source', false);
    expect(health.penalty('source'), 3);
    expect(health.paused('source'), isTrue);
    now = now.add(const Duration(minutes: 30));
    expect(health.paused('source'), isFalse);

    health.record('source', false);
    expect(health.penalty('source'), 4);
    expect(health.paused('source'), isTrue);
    now = now.add(const Duration(minutes: 30));
    expect(health.paused('source'), isFalse);

    health.record('source', false);
    expect(health.penalty('source'), 5);
    expect(health.paused('source'), isTrue);
    now = now.add(const Duration(hours: 24));
    expect(health.paused('source'), isFalse);

    for (var failure = 6; failure <= 10; failure++) {
      health.record('source', false);
    }
    expect(health.penalty('source'), 10);
    expect(health.paused('source'), isTrue);
    now = now.add(const Duration(days: 7));
    expect(health.paused('source'), isFalse);
  });

  test('success clears the failure streak and any active pause', () {
    final health = SearchHealth(clock: () => DateTime.utc(2026, 12, 30));
    for (var failure = 0; failure < 3; failure++) {
      health.record('source', false);
    }
    expect(health.paused('source'), isTrue);

    health.record('source', true);
    expect(health.penalty('source'), 0);
    expect(health.paused('source'), isFalse);

    health.record('source', false);
    health.record('source', false);
    expect(health.paused('source'), isFalse);
    health.record('source', false);
    expect(health.paused('source'), isTrue);
  });

  test('keeps at most 256 keys and evicts the least recently used key', () {
    final health = SearchHealth();
    for (var index = 0; index < SearchHealth.maxKeys; index++) {
      health.record('key-$index', false);
    }

    // Reading key-0 refreshes it, so key-1 is the least recently used entry.
    expect(health.penalty('key-0'), 1);
    health.record('key-${SearchHealth.maxKeys}', false);

    expect(health.penalty('key-0'), 1);
    expect(health.penalty('key-1'), 0);
    expect(health.penalty('key-2'), 1);
    expect(health.penalty('key-${SearchHealth.maxKeys}'), 1);
  });
}
