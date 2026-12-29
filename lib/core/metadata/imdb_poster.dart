import 'package:dio/dio.dart';

/// Resolve only Metahub posters, and never substitute a fuzzy title match.
abstract final class ImdbPoster {
  static final _pattern = RegExp(
    r'^https://images\.metahub\.space/poster/[^/]+/(tt[0-9]+)/img$',
  );
  static final _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 4),
      receiveTimeout: const Duration(seconds: 5),
    ),
  );
  static final _cache = <String, Future<String?>>{};

  static String? idFor(String url) => _pattern.firstMatch(url)?.group(1);

  static Future<String?> resolve(String id) {
    final existing = _cache[id];
    if (existing != null) return existing;
    if (_cache.length >= 256) _cache.remove(_cache.keys.first);
    final request = _fetch(id);
    _cache[id] = request;
    request.then((value) {
      if (value == null && identical(_cache[id], request)) _cache.remove(id);
    });
    return request;
  }

  static Future<String?> _fetch(String id) async {
    try {
      final response = await _dio.get(
        'https://v2.sg.media-imdb.com/suggestion/t/$id.json',
        options: Options(responseType: ResponseType.json),
      );
      return select(response.data, id);
    } on DioException {
      return null;
    }
  }

  static String? select(Object? data, String id) {
    if (data is! Map || data['d'] is! List) return null;
    for (final row in data['d'] as List) {
      if (row is! Map || row['id'] != id || row['i'] is! Map) continue;
      final url = row['i']['imageUrl'];
      if (url is String &&
          url.startsWith('https://m.media-amazon.com/images/M/')) {
        return url.replaceFirst('._V1_.jpg', '._V1_UX500_.jpg');
      }
    }
    return null;
  }
}
