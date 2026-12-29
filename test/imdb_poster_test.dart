import 'package:cupo_x/core/metadata/imdb_poster.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('only Metahub poster paths trigger lookup', () {
    const root = 'https://images.metahub.space';
    expect(ImdbPoster.idFor('$root/poster/small/tt0241527/img'), 'tt0241527');
    expect(ImdbPoster.idFor('$root/background/small/tt0241527/img'), isNull);
    expect(ImdbPoster.idFor('$root/poster/small/no-id/img'), isNull);
  });

  test(
    'requires exact ID and trusted image host, sizes the matching poster',
    () {
      const base = 'https://m.media-amazon.com/images/M/';
      final data = {
        'd': [
          {
            'id': 'tt1',
            'i': {'imageUrl': '${base}wrong.jpg'},
          },
          {
            'id': 'tt2',
            'i': {'imageUrl': '${base}right._V1_.jpg'},
          },
          {
            'id': 'tt3',
            'i': {'imageUrl': 'https://example.org/other.jpg'},
          },
        ],
      };
      expect(ImdbPoster.select(data, 'tt2'), '${base}right._V1_UX500_.jpg');
      expect(ImdbPoster.select(data, 'tt3'), isNull);
      expect(ImdbPoster.select(data, 'tt4'), isNull);
      expect(ImdbPoster.select(null, 'tt2'), isNull);
    },
  );
}
