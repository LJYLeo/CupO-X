import 'dart:convert';

import 'package:dio/dio.dart';

import '../models/vod_item.dart';

class CinemetaService {
  CinemetaService({Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 8),
              receiveTimeout: const Duration(seconds: 10),
            ),
          );

  static const String siteKey = '__cinemeta';
  static const String siteName = 'Cinemeta';
  static const String _host = 'v3-cinemeta.strem.io';

  final Dio _dio;

  Future<List<CinemetaTitle>> catalog({
    required bool series,
    String query = '',
    int skip = 0,
    CancelToken? cancelToken,
  }) async {
    final type = series ? 'series' : 'movie';
    final normalizedQuery = query.trim();
    final extra = [
      if (normalizedQuery.isNotEmpty)
        'search=${Uri.encodeComponent(normalizedQuery)}',
      if (skip > 0) 'skip=$skip',
    ].join('&');
    final suffix = extra.isEmpty ? '' : '/$extra';
    final uri = Uri.parse('https://$_host/catalog/$type/top$suffix.json');

    final response = await _dio.getUri(uri, cancelToken: cancelToken);
    final json = _asJsonMap(response.data);
    final metas = json?['metas'];
    if (metas is! List) return const [];

    final titles = <CinemetaTitle>[];
    for (final rawMeta in metas) {
      final meta = _asJsonMap(rawMeta);
      if (meta == null) continue;

      final title = CinemetaTitle.fromJson(meta, series: series);
      if (!_imdbId.hasMatch(title.id) || title.title.isEmpty) continue;
      titles.add(title);
    }
    return titles;
  }

  static final _imdbId = RegExp(r'^tt[0-9]+$');

  Future<CinemetaTitle?> detail(
    String imdbId, {
    required bool series,
    CancelToken? cancelToken,
  }) async {
    final normalizedId = imdbId.trim();
    if (!_imdbId.hasMatch(normalizedId)) return null;

    final type = series ? 'series' : 'movie';
    final response = await _dio.getUri(
      Uri.parse(
        'https://$_host/meta/$type/${Uri.encodeComponent(normalizedId)}.json',
      ),
      cancelToken: cancelToken,
      options: Options(
        validateStatus: (status) => status == 200 || status == 404,
      ),
    );
    final json = _asJsonMap(response.data);
    if (json == null) return null;

    final meta = _asJsonMap(json['meta']) ?? json;
    final title = CinemetaTitle.fromJson(meta, series: series);
    if (title.id != normalizedId ||
        title.title.isEmpty ||
        title.series != series) {
      return null;
    }
    return title;
  }
}

class CinemetaTitle {
  const CinemetaTitle({
    required this.id,
    required this.title,
    required this.posterUrl,
    required this.description,
    required this.year,
    required this.series,
    this.episodes = const [],
  });

  final String id;
  final String title;
  final String posterUrl;
  final String description;
  final String year;
  final bool series;
  final List<CinemetaEpisode> episodes;

  factory CinemetaTitle.fromJson(Map<String, dynamic> json, {bool? series}) {
    final type = _stringValue(json['type']).toLowerCase();
    final parsedSeries = switch (type) {
      'series' => true,
      'movie' => false,
      _ => series ?? false,
    };

    final rawEpisodes = json['videos'] is List
        ? json['videos']
        : json['episodes'];
    final episodes = <CinemetaEpisode>[];
    if (rawEpisodes is List) {
      for (final rawEpisode in rawEpisodes) {
        final episode = _asJsonMap(rawEpisode);
        if (episode == null) continue;

        final parsedEpisode = CinemetaEpisode.fromJson(episode);
        if (parsedEpisode != null) episodes.add(parsedEpisode);
      }
    }

    return CinemetaTitle(
      id: _stringValue(json['id']),
      title: _firstNonEmpty([json['name'], json['title']]),
      posterUrl: _firstNonEmpty([json['poster'], json['posterUrl']]),
      description: _firstNonEmpty([json['description'], json['overview']]),
      year: _firstNonEmpty([json['year'], json['releaseInfo']]),
      series: parsedSeries,
      episodes: List.unmodifiable(episodes),
    );
  }

  VodItem toVodItem() {
    return VodItem(
      id: id,
      siteKey: CinemetaService.siteKey,
      siteName: CinemetaService.siteName,
      title: title,
      posterUrl: posterUrl,
      year: year,
      typeName: series ? '电视剧' : '电影',
      content: description,
      playSources: const [],
    );
  }
}

class CinemetaEpisode {
  const CinemetaEpisode({
    required this.season,
    required this.episode,
    required this.title,
    this.releasedAt,
  });

  final int season;
  final int episode;
  final String title;
  final DateTime? releasedAt;

  static CinemetaEpisode? fromJson(Map<String, dynamic> json) {
    final season = _intValue(json['season']);
    final episode = _intValue(json['episode']);
    if (season == null || season <= 0 || episode == null || episode <= 0) {
      return null;
    }

    final title = _firstNonEmpty([json['title'], json['name']]);
    return CinemetaEpisode(
      season: season,
      episode: episode,
      title: title.isNotEmpty ? title : 'Episode $episode',
      releasedAt: DateTime.tryParse(_stringValue(json['released'])),
    );
  }
}

Map<String, dynamic>? _asJsonMap(Object? value) {
  if (value is Map<String, dynamic>) return value;
  if (value is Map) return Map<String, dynamic>.from(value);
  if (value is String) {
    try {
      final decoded = jsonDecode(value);
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } on FormatException {
      return null;
    }
  }
  return null;
}

String _stringValue(Object? value) => value?.toString().trim() ?? '';

String _firstNonEmpty(List<Object?> values) {
  for (final value in values) {
    final text = _stringValue(value);
    if (text.isNotEmpty) return text;
  }
  return '';
}

int? _intValue(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim());
  return null;
}
