import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/cloud/pan_resolver.dart';
import '../../core/player/route_probe.dart';
import '../../core/player/quality_policy.dart';
import '../../core/player/media_quality.dart';
import '../../core/sources/direct_routes.dart';
import '../../core/models/media_meta.dart';
import '../../core/models/playback_models.dart';
import '../../core/models/vod_item.dart';
import '../../core/sources/cinemeta_service.dart';
import '../../core/sources/source_manager.dart';
import '../../core/sources/subscription_match.dart';
import '../../core/utils/episode_hint.dart';
import '../../core/utils/media_type.dart';
import '../../core/utils/episode_version_grouper.dart';
import '../../core/utils/season_matcher.dart';
import '../../core/utils/title_cleaner.dart';
import '../theme/cupo_theme.dart';
import '../widgets/cinema_backdrop.dart';
import '../widgets/episode_picker_widgets.dart';
import '../widgets/tv_focusable.dart';
import '../widgets/subscription_matches.dart';
import 'player_page.dart';
import 'torrentio_page.dart';

/// Full-bleed immersive detail page (zero mini-player window!) featuring
/// `CinemaBackdrop`, metadata & expandable synopsis, primary red Play/Resume
/// CTA, Favorite / Search-same-title / Reverse-order controls, route pills
/// with automatic cloud-drive share expansion, and paginated episode grid.
class DetailPage extends StatefulWidget {
  const DetailPage({
    super.key,
    required this.sourceManager,
    required this.initialItem,
    this.backups = const [],
    this.choices = const [],
    this.onChoose,
    this.searchQuery,
    this.onSearchSameTitle,
    this.onOpenCloudSettings,
  });

  final SourceManager sourceManager;
  final VodItem initialItem;
  final List<VodItem> backups;
  final List<VodItem> choices;
  final ValueChanged<VodItem>? onChoose;
  final String? searchQuery;
  final ValueChanged<String>? onSearchSameTitle;
  final VoidCallback? onOpenCloudSettings;

  /// Resolves the cloud drive provider for a single episode.
  static PanProvider? detectPanProviderForEpisode(PlayEpisode ep) {
    switch (ep.panProvider.trim().toLowerCase()) {
      case 'quark':
        return PanProvider.quark;
      case 'uc':
        return PanProvider.uc;
      case 'cloud115':
        return PanProvider.cloud115;
      case 'baidu':
        return PanProvider.baidu;
    }
    return PanResolver.detectProvider(ep.url);
  }

  /// Resolves the cloud drive provider representing [source], if any.
  static PanProvider? detectPanProviderForSource(PlaySource source) {
    for (final ep in source.episodes) {
      final p = detectPanProviderForEpisode(ep);
      if (p != null) return p;
    }
    return _nameProvider(source.name);
  }

  static PanProvider? _nameProvider(String name) {
    final lower = name.toLowerCase();
    if (lower.contains('115')) return PanProvider.cloud115;
    if (lower.contains('百度')) return PanProvider.baidu;
    if (lower.contains('夸克')) return PanProvider.quark;
    if (lower.contains('uc')) return PanProvider.uc;
    return null;
  }

  /// Preserves Quark filenames and formats other episode labels.
  static String formatEpisodeChipLabel(
    PlayEpisode ep, {
    PlaySource? source,
    int index = 0,
    int maxLen = 34,
  }) {
    final provider = detectPanProviderForEpisode(ep) ??
        (source != null ? detectPanProviderForSource(source) : null);
    if (ep.isExpandedPanFile && provider == PanProvider.quark) {
      return _originalFileName(ep);
    }
    final code = _panEpisodeCode(ep, 1);
    if (code != null) return code;
    return _resolvedLabel(ep, provider, index, maxLen);
  }

  static String _originalFileName(PlayEpisode episode) =>
      episode.panFileName.isEmpty ? episode.name : episode.panFileName;

  static String? _panEpisodeCode(PlayEpisode ep, int defaultSeason) {
    if (!ep.isExpandedPanFile) return null;
    final hint = episodeHint(EpisodePickerHelper.fullTitle(ep));
    final episode = hint.episode;
    if (episode == null) return null;
    return formatSeasonEpisode(hint.season ?? defaultSeason, episode);
  }

  static String _resolvedLabel(
      PlayEpisode ep, PanProvider? provider, int index, int maxLen) {
    if (provider == null) {
      return _formatEpisodeLabel(ep.name, maxLen: maxLen);
    }

    final prefix = switch (provider) {
      PanProvider.quark => '[夸克]',
      PanProvider.uc => '[UC]',
      PanProvider.baidu => '[百度]',
      PanProvider.cloud115 => '[115]',
    };
    final bodyMaxLen = (maxLen - prefix.length - 1).clamp(10, maxLen);
    final rawCandidate = ep.isExpandedPanFile
        ? EpisodePickerHelper.fullTitle(ep)
        : _chooseCleanCandidate(ep, provider);
    if (ep.isExpandedPanFile &&
        RegExp(r'^\d+(?:\.\w+)?$').hasMatch(rawCandidate)) {
      return '$prefix 文件 $rawCandidate';
    }
    final purified = _purifyPanResourceSpec(
      rawCandidate,
      index: index,
      maxLen: bodyMaxLen,
    );
    return '$prefix $purified';
  }

  static String _chooseCleanCandidate(PlayEpisode ep, PanProvider provider) {
    final name = ep.name.trim();
    final fileName = ep.panFileName.trim();
    final isGenericName = name.isEmpty ||
        RegExp(
          r'^(?:夸克|UC|百度|115)?\s*(?:网盘)?\s*#?\d+$',
          caseSensitive: false,
        ).hasMatch(name) ||
        name == provider.displayName;
    if (isGenericName && fileName.isNotEmpty) return fileName;
    if (name.isNotEmpty) return name;
    return fileName;
  }

  static String _purifyPanResourceSpec(
    String raw, {
    required int index,
    required int maxLen,
  }) {
    var s = raw
        .replaceAll(RegExp(r'https?://\S+'), ' ')
        .replaceAll(
          RegExp(
            r'\.(?:mp4|mkv|avi|mov|flv|ts|m4v|webm|rmvb|wmv|mpg|mpeg|iso)$',
            caseSensitive: false,
          ),
          '',
        )
        .replaceAll(RegExp(r'[【\[](?:更多|关注|微信|资源|分享|首发|压制|字幕组)[^】\]]*[】\]]'), ' ')
        .replaceAll(
          RegExp(
            r'(?:115\s*网盘|百度网盘|夸克网盘|UC\s*网盘|网盘资源|转存观看|复制链接|立即下载)',
            caseSensitive: false,
          ),
          ' ',
        )
        .trim();

    if (s.isEmpty || RegExp(r'^#?\d+$').hasMatch(s)) {
      return '资源${index + 1}';
    }

    // Preserve full descriptive variety/dated cloud filenames (e.g.
    // `2026.10.29_第3期（下）加更版_4K`) so different editions under the same
    // episode never collapse into duplicate `第03集 · 4K` chips. Bare movie
    // qualifiers like `加长版`/`完整版` are excluded so movies such as
    // `指环王.2001.加长版.2160p.REMUX.mkv` still purify cleanly below.
    final isDescriptiveVariety = RegExp(
      r'(?:20\d{2}[.\-_]\d{1,2}[.\-_]\d{1,2}|第\s*\d+\s*期|正片|加更|沉浸|纯享|抢鲜|先导|幕后|衍生|花絮|未播|彩蛋|特辑|番外|会员版|直拍|陪看)',
    ).hasMatch(s);
    if (isDescriptiveVariety) {
      final cleanedVariety = s.replaceAll(RegExp(r'\s+'), ' ').trim();
      return _formatEpisodeLabel(cleanedVariety, maxLen: maxLen);
    }

    // Extract explicit episode marker (S01E01 / EP01 / E01 / 第01集 / SP01).
    String? epToken;
    final seMatch =
        RegExp(r'\b(S\d{1,2}E\d{1,3})\b', caseSensitive: false).firstMatch(s);
    if (seMatch != null) {
      epToken = seMatch.group(1)!.toUpperCase();
    } else {
      final zhEpMatch = RegExp(r'第\s*0*(\d{1,4})\s*[集话期]').firstMatch(s);
      if (zhEpMatch != null) {
        final numStr = zhEpMatch.group(1)!.padLeft(2, '0');
        epToken = '第$numStr集';
      } else {
        final eMatch = RegExp(
          r'(?:^|[\s._\-\[\(])(EP?\d{1,4}|SP\d{1,2}|OVA\d{1,2})(?:$|[\s._\-\]\)])',
          caseSensitive: false,
        ).firstMatch(s);
        if (eMatch != null) {
          epToken = eMatch.group(1)!.toUpperCase();
        }
      }
    }

    // Extract standardized quality & edition tags.
    final specs = <String>[];
    void addSpec(String tag) {
      if (!specs.contains(tag)) specs.add(tag);
    }

    final upper = s.toUpperCase();
    if (upper.contains('4K') || upper.contains('2160P')) {
      addSpec('4K');
    } else if (upper.contains('1080P')) {
      addSpec('1080P');
    } else if (upper.contains('720P')) {
      addSpec('720P');
    }

    if (s.contains('杜比视界') ||
        upper.contains('DOLBY VISION') ||
        RegExp(r'(?:^|[\s._\-])DV(?:$|[\s._\-])').hasMatch(upper)) {
      addSpec('杜比视界');
    }
    if (upper.contains('HDR10+')) {
      addSpec('HDR10+');
    } else if (upper.contains('HDR')) {
      addSpec('HDR');
    }
    if (s.contains('原盘') ||
        upper.contains('REMUX') ||
        upper.contains('BDMV')) {
      addSpec('原盘');
    } else if (s.contains('蓝光') || upper.contains('BLURAY')) {
      addSpec('蓝光');
    }
    if (upper.contains('60FPS') || s.contains('高帧率') || s.contains('高码')) {
      addSpec('高码');
    }
    if (s.contains('特效字幕')) {
      addSpec('特效字幕');
    } else if (s.contains('国粤双语') || s.contains('双语')) {
      addSpec('双语');
    } else if (s.contains('中字') || s.contains('内嵌字幕')) {
      addSpec('中字');
    }

    if (epToken != null) {
      if (specs.isEmpty) return epToken;
      return '$epToken · ${specs.take(2).join(' ')}';
    }

    if (specs.isNotEmpty) {
      // Preserve short edition qualifiers if present (e.g. IMAX / 导剪版).
      if (upper.contains('IMAX')) addSpec('IMAX');
      if (s.contains('导剪版') || s.contains('导演剪辑版')) addSpec('导剪版');
      if (s.contains('加长版')) addSpec('加长版');
      return _formatEpisodeLabel(specs.take(3).join(' '), maxLen: maxLen);
    }

    // No standard spec token matched (e.g. custom named folder/edition):
    // clean separators & release-group clutter into a concise readable label.
    final normalized = s
        .replaceAll(
          RegExp(
            r'\b(?:WEB-?DL|WEBRip|x26[45]|H\.?26[45]|HEVC|AVC|AAC|DDP?5\.1|Atmos|DTS(?:-HD)?)\b',
            caseSensitive: false,
          ),
          ' ',
        )
        .replaceAll(RegExp(r'[._]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (normalized.isEmpty) return '资源${index + 1}';
    return _formatEpisodeLabel(normalized, maxLen: maxLen);
  }

  /// Preserves both leading title and trailing quality/edition tokens when
  /// displaying long cloud-drive filenames so different 4K versions remain distinct.
  static String _formatEpisodeLabel(String raw, {int maxLen = 32}) {
    final s = raw.trim();
    if (s.length <= maxLen) return s;
    final head = (maxLen * 0.56).floor();
    final tail = maxLen - head - 1;
    if (head <= 4 || tail <= 4) return s;
    return '${s.substring(0, head)}…${s.substring(s.length - tail)}';
  }

  @override
  State<DetailPage> createState() => _DetailPageState();
}

/// Caches display labels by route and season, with links outside the video list.
class EpisodeRouteLabels {
  EpisodeRouteLabels._(PlaySource source, int defaultSeason) {
    providers = source.episodes
        .map(DetailPage.detectPanProviderForEpisode)
        .toList(growable: false);
    requiredProviders = providers.nonNulls.toSet();
    provider =
        requiredProviders.firstOrNull ?? DetailPage._nameProvider(source.name);
    videoIndices = [
      for (final (index, ep) in source.episodes.indexed)
        if (!ep.isPanLink || ep.isExpandedPanFile) index,
    ];
    final codes = source.episodes
        .map((ep) => DetailPage._panEpisodeCode(ep, defaultSeason))
        .toList(growable: false);
    if (videoIndices.every((i) => codes[i] != null)) {
      videoIndices.sort((a, b) {
        final order = TitleCleaner.naturalEpisodeCompare(codes[a]!, codes[b]!);
        if (order != 0) return order;
        final quality = episodeQuality(source, b).rank.compareTo(episodeQuality(source, a).rank);
        return quality == 0 ? a.compareTo(b) : quality;
      });
    }
    final counts = <String, int>{};
    for (final code in codes.nonNulls) {
      counts.update(code, (count) => count + 1, ifAbsent: () => 1);
    }
    labels = List.generate(source.episodes.length, (i) {
      final ep = source.episodes[i];
      final episodeProvider = providers[i] ?? provider;
      if (ep.isExpandedPanFile && episodeProvider == PanProvider.quark) {
        return DetailPage._originalFileName(ep);
      }
      final code = codes[i];
      if (code == null) {
        return DetailPage._resolvedLabel(ep, episodeProvider, i, 160);
      }
      if (counts[code] == 1) return code;
      return DetailPage._formatEpisodeLabel(
        '$code · ${EpisodePickerHelper.fullTitle(ep)}',
        maxLen: 160,
      );
    }, growable: false);
    hasLongNames = EpisodePickerHelper.hasLongTitles(
      [for (final index in videoIndices) labels[index]],
    );
  }

  static final _cache = Expando<Map<int, EpisodeRouteLabels>>();
  factory EpisodeRouteLabels(PlaySource source, {int defaultSeason = 1}) =>
      (_cache[source] ??= {}).putIfAbsent(
        defaultSeason,
        () => EpisodeRouteLabels._(source, defaultSeason),
      );

  late final List<PanProvider?> providers;
  late final Set<PanProvider> requiredProviders;
  late final PanProvider? provider;
  late final List<String> labels;
  late final List<int> videoIndices;
  late final bool hasLongNames;

  int get directoryCount => labels.length - videoIndices.length;

  String get countLabel {
    return [
      if (videoIndices.isNotEmpty || directoryCount == 0)
        '${videoIndices.length} 个视频',
      if (directoryCount > 0) '$directoryCount 个目录',
    ].join(' · ');
  }

  int originalIndex(int displayIndex, bool reversed) => videoIndices[
      reversed ? videoIndices.length - 1 - displayIndex : displayIndex];
}

class _DetailPageState extends State<DetailPage> {
  static const int _pageChunkSize = 20;
  static final _update = RegExp(r'^更新(?:至|到)?第?(\d+)([集话期])$');
  static final _complete = RegExp(
    r'^(?:(?:已?完结|已?完播)[·，,/]?)?全(\d+)([集话期])$',
  );

  static final _finalEpisode = RegExp(r'^第?(\d+)([集话期])(?:已?完结|已?完播)$');

  // Progress belongs to the selected source. File counts can include editions.
  static ({String text, bool ongoing})? _progress(String remark) {
    final value = remark.replaceAll(RegExp(r'\s+'), '');
    if (const {'已完结', '完结', '已完播', '完播', '全集'}.contains(value)) {
      return (text: '已完结', ongoing: false);
    }
    final update = _update.firstMatch(value);
    final match = update ?? _complete.firstMatch(value) ?? _finalEpisode.firstMatch(value);
    if (match == null) return null;
    final count = int.tryParse(match[1]!);
    if (count == null || count < 1) return null;
    final amount = '$count${match[2]}';
    return (
      text: update != null ? '更新至第$amount' : '已完结 · 全$amount',
      ongoing: update != null,
    );
  }

  late VodItem _vod;
  RouteProbe? _probe;
  Map<int, Duration> _latencies = const {};
  Map<int, double> _speeds = const {};
  int? _recommended;
  PlaySource? _filteredRoute;
  final _movie = Expando<bool>();
  final _movieOrder = Expando<List<int>>();


  List<int> _visibleVideos(PlaySource source) {
    final indices = EpisodeRouteLabels(source, defaultSeason: _defaultSeason).videoIndices;
    final movie = _movie[_routeVod] ??= isSeriesVod(_routeVod) == false;
    final ordered = movie ? (_movieOrder[source] ??= indices.toList()..sort((a, b) {
      final order = episodeQuality(source, b).rank.compareTo(episodeQuality(source, a).rank);
      return order == 0 ? a.compareTo(b) : order;
    })) : indices;
    if (_filteredRoute != source) return ordered;
    return ordered.where((i) => episodeQuality(source, i).height >= 2160).toList();
  }

  // Keep storage indices stable even when the displayed order changes.
  List<int> _rankedRoutes(List<PlaySource> routes) {
    final indices = routes.asMap().keys.toList();
    final ranks = routes.map((route) {
      final first = _visibleVideos(route).firstOrNull;
      return first == null ? 0 : episodeQuality(route, first).rank;
    }).toList();
    indices.sort((a, b) {
      final rank = ranks[b].compareTo(ranks[a]);
      return rank != 0 ? rank : a.compareTo(b);
    });
    return indices;
  }

  @override
  void dispose() {
    _probe?.close();
    super.dispose();
  }

  Future<void> _measureRoutes() async {
    final vod = _routeVod;
    final routes = vod.playSources;
    if (_probe != null || routes.isEmpty) return;
    final originalIndex = _selectedRouteIndex;
    final current = routes[originalIndex];
    final first = _visibleVideos(current).firstOrNull ?? 0;
    final episode = _history?.routeIndex == _selectedRouteIndex
        ? (matchEpisode(_history!.episodeName, current) ?? first) : first;
    final urls = <int, Uri>{};
    final qualities = <int, MediaQuality>{};
    for (final i in [_selectedRouteIndex, ..._rankedRoutes(routes)]) {
      if (urls.length >= 6) break;
      final route = routes[i];
      if (!directRoute(route)) continue;
      final index = i == _selectedRouteIndex ? episode
          : correspondingEpisode(current, episode, route);
      if (index != null && index < route.episodes.length) {
        urls[i] = Uri.parse(route.episodes[index].url);
        qualities[i] = episodeQuality(route, index);
      }
    }
    final probe = RouteProbe();
    setState(() => _probe = probe);
    final results = await probe.run(urls);
    if (!mounted) return;
    setState(() => _probe = null);
    if (_routeVod != vod ||
        _showTorrentio ||
        _isOpeningPlayer ||
        originalIndex != _selectedRouteIndex) {
      return;
    }
    final best = recommendRoute(results, probe.speedsMbps, qualities);
    setState(() {
      _latencies = results;
      _speeds = probe.speedsMbps;
      _recommended = best;
    });
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(
      best == null ? '未取得媒体测速样本，仍可手动播放' :
      '测速推荐：${routes[best].name} · 已保留当前线路',
    )));
  }

  MediaMeta? _meta;
  CinemetaTitle? _matchedCinemetaTitle;
  WatchHistoryItem? _history;
  bool _isFavorite = false;
  bool _isOpeningPlayer = false;
  bool _isLoadingDetail = true;
  String _detailError = '';
  bool _synopsisExpanded = false;
  bool _reversedOrder = false;
  int _selectedRouteIndex = 0;
  int _selectedChunkIndex = 0;
  bool _selectedTorrentio = false;
  bool _openedTorrentio = false;
  VodItem? _subscription;
  VodItem get _routeVod => _subscription ?? _vod;
  int get _defaultSeason => episodeHint(_routeVod.title).season ?? 1;
  int _requestId = 0;
  String? _pendingKey;
  bool get _isCinemeta => _vod.siteKey == CinemetaService.siteKey;
  bool get _showTorrentio =>
      widget.sourceManager.torrentioEnabled &&
      ((_isCinemeta && _subscription == null) || _selectedTorrentio);

  @override
  void initState() {
    super.initState();
    _vod = _withOrderedRoutes(widget.initialItem);
    _refreshLocalState();
    _loadMetadataAndDetail();
  }

  void _refreshLocalState() {
    final storage = widget.sourceManager.storage;
    _history = storage.findWatchHistory(_routeVod.siteKey, _routeVod.id);
    _isFavorite = storage.isFavorite(_vod.siteKey, _vod.id);
    final history = _history;
    if (history != null && _routeVod.playSources.isNotEmpty) {
      final resume = locateVodResume(_routeVod, history.routeIndex,
          history.episodeIndex, history.episodeName);
      _history = resume == null ? null : history.copyWith(
          routeIndex: resume.route, episodeIndex: resume.episode);
      _selectedRouteIndex = resume?.route ?? 0;
      if (resume != null) {
        final visible = _visibleVideos(_routeVod.playSources[resume.route]);
        final index = visible.indexOf(resume.episode);
        _selectedChunkIndex = index < 0 ? 0 : index ~/ _pageChunkSize;
      }
    }
    if (_history == null && _routeVod.playSources.isNotEmpty) {
      final routes = _routeVod.playSources;
      _selectedRouteIndex = _rankedRoutes(routes).firstWhere(
        (i) => routes[i].episodes.isNotEmpty && !_routeNeedsCloudBinding(routes[i]),
        orElse: () => 0,
      );
    }
  }

  Future<void> _chooseSubscription(VodItem hit) async {
    if (_pendingKey == hit.vodKey || _isOpeningPlayer) return;
    final request = ++_requestId;
    if (_subscription?.vodKey == hit.vodKey) {
      setState(() {
        _pendingKey = null;
        _selectedTorrentio = false;
      });
      return;
    }
    setState(() => _pendingKey = hit.vodKey);
    try {
      final detail = await widget.sourceManager.loadDetail(hit);
      if (!mounted || request != _requestId || ModalRoute.of(context)?.isCurrent == false) return;
      if (subscriptionMatch(_vod, detail, query: widget.searchQuery) == null ||
          !detail.playSources.any((route) => route.episodes.isNotEmpty)) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('站源详情不匹配或暂无可播放线路，请换源')),
        );
        return;
      }
      setState(() {
        _subscription = _withOrderedRoutes(detail);
        _selectedTorrentio = false;
        _selectedRouteIndex = 0;
        _selectedChunkIndex = 0;
        _reversedOrder = false;
        _latencies = const {};
        _speeds = const {};
        _recommended = null;
        _refreshLocalState();
      });
    } catch (_) {
      if (mounted && request == _requestId) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('订阅线路加载失败，请重试或换源')),
        );
      }
    } finally {
      if (mounted && request == _requestId) setState(() => _pendingKey = null);
    }
  }

  Future<void> _loadMetadataAndDetail() async {
    if (_isCinemeta) {
      setState(() => _isLoadingDetail = false);
      return;
    }
    if (mounted) {
      setState(() {
        _isLoadingDetail = true;
        _detailError = '';
      });
    }
    final metaFuture = widget.sourceManager.mediaMetaService.fetchMeta(
      _vod.title,
      rawYear: _vod.year,
    );
    final detailFuture = widget.sourceManager.loadDetail(
      _vod,
      expandPanShares: true,
    );

    metaFuture.then((meta) {
      if (mounted && meta != null && (_vod.year.isEmpty || meta.year == _vod.year)) {
        setState(() => _meta = meta);
      }
    }).catchError((_) {});

    try {
      final detailed = _withOrderedRoutes(await detailFuture);
      if (!mounted) return;
      setState(() {
        _vod = detailed;
        if (_vod.year.isNotEmpty && _meta?.year != _vod.year) _meta = null;
        _isLoadingDetail = false;
        _detailError = '';
        _selectedRouteIndex = 0;
        _refreshLocalState();
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoadingDetail = false;
          _refreshLocalState();
          _detailError = '详情加载失败：$e';
        });
      }
    }
  }

  Future<void> _toggleFavorite() async {
    final added = await widget.sourceManager.storage.toggleFavorite(
      FavoriteItem(
        vodKey: _vod.vodKey,
        siteKey: _vod.siteKey,
        siteName: _vod.siteName,
        vodId: _vod.id,
        title: TitleCleaner.cleanTitle(_vod.title),
        posterUrl: _vod.posterUrl,
        remarks: _vod.remarks,
        year: _vod.year,
        addedAt: DateTime.now().millisecondsSinceEpoch,
      ),
    );
    if (!mounted) return;
    setState(() => _isFavorite = added);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(added ? '已加入我的片单' : '已从我的片单移除')),
    );
  }

  PlaySource? _readingDirectories;

  Future<void> _readDirectories(VodItem vod, int routeIndex) async {
    if (_readingDirectories != null || _isLoadingDetail) return;
    final source = vod.playSources[routeIndex];
    setState(() => _readingDirectories = source);
    try {
      final expanded = await widget.sourceManager.expandPanRoute(
        source, targetSeason: SeasonMatcher.seasonOfTitle(vod.title),
      );
      if (!mounted || _routeVod != vod) return;
      if (identical(expanded, source)) {
        if (!_showTorrentio && _selectedRouteIndex == routeIndex &&
            ModalRoute.of(context)?.isCurrent != false) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('未能读取网盘视频，请重试或切换线路')),
          );
        }
        return;
      }
      final routes = [...vod.playSources];
      final groups = EpisodeVersionGrouper.groupSource(expanded);
      routes.replaceRange(routeIndex, routeIndex + 1, groups);
      final updated = vod.copyWith(playSources: routes);
      setState(() {
        if (_subscription != null) {
          _subscription = updated;
        } else {
          _vod = updated;
        }
        if (_selectedRouteIndex > routeIndex) {
          _selectedRouteIndex += groups.length - 1;
        }
        _latencies = const {};
        _speeds = const {};
        _recommended = null;
        final history = _history;
        if (history != null) {
          final resume = locateVodResume(updated, history.routeIndex,
              history.episodeIndex, history.episodeName);
          _history = resume == null ? null : history.copyWith(
              routeIndex: resume.route, episodeIndex: resume.episode);
          if (history.routeIndex == routeIndex && _selectedRouteIndex == routeIndex &&
              resume != null) {
            _selectedRouteIndex = resume.route;
          }
        }
      });
    } finally {
      if (mounted) setState(() => _readingDirectories = null);
    }
  }

  Future<void> _openPlayer({
    required int routeIndex,
    required int episodeIndex,
    int positionMs = 0,
  }) async {
    if (_isOpeningPlayer) return;
    if (_pendingKey != null) {
      _requestId++;
      setState(() => _pendingKey = null);
    }
    _isOpeningPlayer = true;
    try {
      if (_routeVod.playSources.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('当前影片暂无可播放线路')),
        );
        return;
      }
      if (routeIndex < 0 || routeIndex >= _routeVod.playSources.length) return;
      final route = _routeVod.playSources[routeIndex];
      if (episodeIndex < 0 || episodeIndex >= route.episodes.length) return;
      final defaultSeason = _defaultSeason;
      final videoIndices = EpisodeRouteLabels(route, defaultSeason: defaultSeason)
          .videoIndices;
      final videoIndex = videoIndices.indexOf(episodeIndex);
      if (videoIndex < 0) return;
      final vod = _routeVod.copyWith(playSources: [
        for (final source in _routeVod.playSources)
          source.copyWith(episodes: [
            for (final index in EpisodeRouteLabels(source, defaultSeason: defaultSeason)
                .videoIndices)
              source.episodes[index],
          ]),
      ]);
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => PlayerPage.vod(
            sourceManager: widget.sourceManager,
            vod: _subscription == null ? withBackups(vod, widget.backups) : vod,
            initialRouteIndex: routeIndex,
            initialEpisodeIndex: videoIndex,
            initialPositionMs: positionMs,
            initialQualityLabel: _history?.routeIndex == routeIndex ? _history!.qualityLabel : '',
            onOpenCloudSettings: () {
              Navigator.of(context).maybePop();
              widget.onOpenCloudSettings?.call();
            },
          ),
        ),
      );
      if (mounted) {
        setState(_refreshLocalState);
      }
    } finally {
      _isOpeningPlayer = false;
    }
  }

  PanProvider? _detectSourcePanProvider(PlaySource source) =>
      EpisodeRouteLabels(source).provider;

  bool _routeNeedsCloudBinding(PlaySource source) {
    final storage = widget.sourceManager.storage;
    for (final provider in EpisodeRouteLabels(source).requiredProviders) {
      if (provider == PanProvider.quark &&
          storage.quarkCookie.trim().isEmpty) {
        return true;
      }
      if (provider == PanProvider.uc && storage.ucCookie.trim().isEmpty) {
        return true;
      }
      if (provider == PanProvider.cloud115 &&
          storage.cloud115Cookie.trim().isEmpty) {
        return true;
      }
      if (provider == PanProvider.baidu &&
          storage.baiduCookie.trim().isEmpty) {
        return true;
      }
    }
    return false;
  }

  VodItem _withOrderedRoutes(VodItem item) {
    if (item.playSources.length <= 1) return item;
    final indexed = item.playSources.asMap().entries.toList();
    int tierFor(PlaySource source) {
      final pan = _detectSourcePanProvider(source);
      if (pan == null) return 1; // Direct HTTP / HLS immediately playable
      return _routeNeedsCloudBinding(source) ? 2 : 0; // Bound pan routes #1!
    }

    indexed.sort((a, b) {
      final cmp = tierFor(a.value).compareTo(tierFor(b.value));
      return cmp != 0 ? cmp : a.key.compareTo(b.key);
    });
    return item.copyWith(
      playSources: [for (final e in indexed) e.value],
    );
  }

  String _buildRoutePillLabel(PlaySource source) {
    final count = source.episodes.length;
    final pan = _detectSourcePanProvider(source);
    if (pan == null) {
      final clean = source.name.trim();
      return clean.contains('直连') ? '$clean ($count)' : '$clean ($count) · 直连';
    }
    final summary = EpisodeRouteLabels(source).countLabel;
    final bound = !_routeNeedsCloudBinding(source);
    final bindTag = bound ? '已绑定' : '未绑·点此扫码';
    final routeName =
        source.name.trim().isNotEmpty ? source.name.trim() : pan.displayName;
    if (pan == PanProvider.baidu) {
      return '$routeName ($summary) · $bindTag · 原画优先';
    }
    return '$routeName ($summary) · $bindTag';
  }

  String _bindingPromptForRoute(PlaySource source) {
    final pan = _detectSourcePanProvider(source);
    return switch (pan) {
      PanProvider.cloud115 =>
        '请扫码登录或粘贴 Cookie 绑定 115 网盘。优先原画，转码需确认。',
      PanProvider.baidu =>
        '该线路为百度网盘资源（优先原画，转码需确认），扫码或粘贴 Cookie 绑定后可尝试播放。',
      PanProvider.quark =>
        '该线路为夸克网盘原画资源，扫码登录或粘贴 Cookie 后可尝试原画播放。',
      PanProvider.uc =>
        '该线路为 UC 网盘原画资源，绑定 UC Cookie 后可尝试原画播放。',
      null =>
        '该线路为网盘原画资源，绑定夸克 / UC / 百度 / 115 账号后可尝试原画播放。',
    };
  }

  @override
  Widget build(BuildContext context) {
    final isWide = CupoBreakpoints.isWide(context);
    final viewPadding = MediaQuery.paddingOf(context);
    final cleanTitle = TitleCleaner.cleanTitle(_vod.title);
    final matched = _matchedCinemetaTitle;
    final effectiveYear = matched != null && matched.year.isNotEmpty
        ? matched.year
        : _vod.year.isNotEmpty
            ? _vod.year
            : (_meta?.year ?? '');
    final parsedScore = TitleCleaner.extractScore(_vod.score) ??
        ((_meta != null && _meta!.hasValidRating) ? _meta!.rating : null);
    final overview =
        _vod.content.isNotEmpty ? _vod.content : (_meta?.overview ?? '');
    final metaGenres = _meta?.genres ?? const <String>[];
    final existingGenreTags = <String>[
      if (_vod.typeName.isNotEmpty) _vod.typeName,
      ...metaGenres,
    ];
    final cleanRemark = _showTorrentio
        ? ''
        : TitleCleaner.cleanRemarks(_routeVod.remarks);
    final progress = _progress(cleanRemark);
    final showRemarkPill = cleanRemark.isNotEmpty &&
        progress == null &&
        !TitleCleaner.isDuplicateRemarks(cleanRemark, existingGenreTags);

    final cleanDirector = TitleCleaner.cleanPeopleList(_vod.director);
    final cleanActor = TitleCleaner.cleanPeopleList(_vod.actor);

    final activeSource = _routeVod.playSources.isNotEmpty
        ? _routeVod.playSources[_selectedRouteIndex.clamp(0, _routeVod.playSources.length - 1)]
        : null;

    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        // Keep Escape / browserBack for desktop keyboards; Android TV hardware
        // KEYCODE_BACK natively pops this route once via didPopRoute without
        // leaking a second back event to the underlying CupoShell.
        const SingleActivator(LogicalKeyboardKey.escape): () {
          Navigator.of(context).maybePop();
        },
        const SingleActivator(LogicalKeyboardKey.browserBack): () {
          Navigator.of(context).maybePop();
        },
      },
      child: Focus(
        canRequestFocus: false,
        child: Scaffold(
          backgroundColor: CupoColors.canvas,
          body: Stack(
            children: [
              CustomScrollView(
                slivers: [
                  SliverToBoxAdapter(
                    child: CinemaBackdrop(
                      title: cleanTitle,
                      posterUrl: _vod.posterUrl,
                      meta: _meta,
                      height: isWide ? 420 : 350,
                      overlay: SafeArea(
                        bottom: false,
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(
                            isWide ? 36 : 18,
                            68,
                            isWide ? 36 : 18,
                            16,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Spacer(),
                              // Title + Metadata Badges
                              ConstrainedBox(
                                constraints: BoxConstraints(
                                  maxWidth: isWide ? 620 : double.infinity,
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      cleanTitle,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: CupoColors.textPrimary,
                                        fontSize: isWide ? 34 : 24,
                                        fontWeight: FontWeight.w800,
                                        height: 1.15,
                                      ),
                                    ),
                                    const SizedBox(height: 12),
                                    Wrap(
                                      spacing: 8,
                                      runSpacing: 8,
                                      children: [
                                        if (parsedScore != null)
                                          _MetaPill(
                                            text:
                                                '★ ${parsedScore.toStringAsFixed(1)}',
                                            color: CupoColors.gold,
                                            background: CupoColors.gold
                                                .withValues(alpha: 0.16),
                                          ),
                                        if (effectiveYear.isNotEmpty)
                                          _MetaPill(text: effectiveYear),
                                        if (_vod.area.isNotEmpty)
                                          _MetaPill(text: _vod.area),
                                        if (_vod.typeName.isNotEmpty)
                                          _MetaPill(text: _vod.typeName),
                                        if (progress != null && progress.ongoing)
                                          _MetaPill(
                                            text: progress.text,
                                            color: CupoColors.success,
                                            background: CupoColors.success
                                                .withValues(alpha: 0.14),
                                          )
                                        else if (progress != null)
                                          _MetaPill(text: progress.text)
                                        else if (showRemarkPill)
                                          _MetaPill(text: cleanRemark),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),

                  // Actions, Cast & Synopsis
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(
                        (isWide ? 36 : 18) + viewPadding.left,
                        0,
                        (isWide ? 36 : 18) + viewPadding.right,
                        viewPadding.bottom,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const SizedBox(height: 8),
                          _buildActionBar(),
                          if (cleanDirector.isNotEmpty ||
                              cleanActor.isNotEmpty) ...[
                            const SizedBox(height: 18),
                            if (cleanDirector.isNotEmpty)
                              Text(
                                '导演：$cleanDirector',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: CupoColors.textSecondary,
                                  fontSize: 13,
                                ),
                              ),
                            if (cleanActor.isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(
                                '主演：$cleanActor',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: CupoColors.textSecondary,
                                  fontSize: 13,
                                ),
                              ),
                            ],
                          ],
                          if (overview.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            CupoFocusableBox(
                              onTap: () => setState(
                                () => _synopsisExpanded = !_synopsisExpanded,
                              ),
                              builder: (_, focused, hovered) => Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 8,
                                ),
                                decoration: BoxDecoration(
                                  color: focused
                                      ? Colors.white.withValues(alpha: 0.06)
                                      : Colors.transparent,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: focused
                                        ? Colors.white.withValues(alpha: 0.85)
                                        : Colors.transparent,
                                    width: 1.5,
                                  ),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      overview,
                                      maxLines: _synopsisExpanded ? 20 : 3,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: CupoColors.textSecondary,
                                        fontSize: 14,
                                        height: 1.6,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      _synopsisExpanded ? '收起简介' : '展开完整简介',
                                      style: const TextStyle(
                                        color: CupoColors.textPrimary,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                          const SizedBox(height: 24),
                          _buildResourceSources(),
                          const SizedBox(height: 8),
                          _buildPlaybackRoutes(activeSource),
                          const SizedBox(height: 48),
                        ],
                      ),
                    ),
                  ),
                ],
              ),

              // Floating glass Back pill pinned at top-left regardless of scroll
              Positioned(
                top: 0,
                left: 0,
                child: SafeArea(
                  bottom: false,
                  child: Padding(
                    padding: const EdgeInsets.only(top: 16, left: 20),
                    child: CupoFocusableBox(
                      ensureVisibleOnFocus: false,
                      onTap: () => Navigator.of(context).maybePop(),
                      builder: (_, focused, hovered) => ClipRRect(
                        borderRadius: BorderRadius.circular(24),
                        child: BackdropFilter(
                          filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 140),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 9,
                            ),
                            decoration: BoxDecoration(
                              color: focused || hovered
                                  ? const Color(0xDD222736)
                                  : const Color(0xB814171F),
                              borderRadius: BorderRadius.circular(24),
                              border: Border.all(
                                color: focused
                                    ? Colors.white
                                    : CupoColors.hairlineStrong,
                                width: focused ? 2.0 : 1.0,
                              ),
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.arrow_back_ios_new_rounded,
                                  size: 15,
                                  color: Colors.white,
                                ),
                                SizedBox(width: 6),
                                Text(
                                  '返回',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _choiceLabel(VodItem hit) {
    final siblings = widget.choices.where((v) => v.siteKey == hit.siteKey).toList();
    if (siblings.length <= 1) {
      return hit.title.contains('臻彩') && !hit.siteName.contains('臻彩')
          ? '${hit.siteName} · 臻彩'
          : hit.siteName;
    }
    final edition = _choiceEdition(hit);
    if (edition.isNotEmpty) return '${hit.siteName} · $edition';
    if (siblings.where((v) => _choiceEdition(v).isEmpty).length == 1) {
      return hit.siteName;
    }
    final index = siblings.indexWhere((v) => v.vodKey == hit.vodKey) + 1;
    return '${hit.siteName} · 版本 $index';
  }

  String _choiceEdition(VodItem hit) {
    if (hit.title.contains('臻彩')) return '臻彩';
    final remark = TitleCleaner.cleanRemarks(hit.remarks);
    return _progress(remark) == null ? remark : '';
  }

  Widget _buildActionBar() {
    final route = _routeVod.playSources.elementAtOrNull(_selectedRouteIndex);
    final videos = route == null
        ? const <int>[]
        : _visibleVideos(route);
    final firstVideo = videos.firstOrNull;
    final hasResume = _history != null &&
        _history!.routeIndex == _selectedRouteIndex &&
        videos.contains(_history!.episodeIndex) &&
        _history!.positionMs > 3000;
    final primaryLabel = hasResume
        ? '继续播放 ${_history!.episodeName} ${formatPlaybackTime(_history!.positionMs)}'
        : '立即播放';

    return Wrap(
      spacing: 12,
      runSpacing: 10,
      children: [
        if (!_showTorrentio && (route == null || firstVideo != null))
          FilledButton.icon(
            autofocus: true,
            onPressed: () {
              if (hasResume) {
                _openPlayer(
                  routeIndex: _selectedRouteIndex,
                  episodeIndex: _history!.episodeIndex,
                  positionMs: _history!.positionMs,
                );
              } else {
                _openPlayer(
                  routeIndex: _selectedRouteIndex,
                  episodeIndex: firstVideo ?? 0,
                );
              }
            },
            icon: const Icon(Icons.play_arrow_rounded, size: 22),
            label: Text(primaryLabel),
          ),
        OutlinedButton.icon(
          onPressed: _toggleFavorite,
          icon: Icon(
            _isFavorite ? Icons.bookmark_rounded : Icons.bookmark_border_rounded,
            size: 18,
            color: _isFavorite ? CupoColors.gold : CupoColors.textPrimary,
          ),
          label: Text(_isFavorite ? '已收藏' : '收藏'),
        ),
        OutlinedButton.icon(
          onPressed: () {
            final kw = TitleCleaner.cleanTitle(_vod.title);
            Navigator.of(context).pop();
            widget.onSearchSameTitle?.call(kw);
          },
          icon: const Icon(Icons.search_rounded, size: 18),
          label: const Text('搜同名'),
        ),
        if (!_showTorrentio && firstVideo != null)
          OutlinedButton.icon(
            onPressed: () => setState(() => _reversedOrder = !_reversedOrder),
            icon: const Icon(Icons.swap_vert_rounded, size: 18),
            label: Text(_reversedOrder ? '正序' : '倒序'),
          ),
      ],
    );
  }

  Widget _buildResourceSources() {
    final hasTorrentio = widget.sourceManager.torrentioEnabled;
    final showTorrentio = _showTorrentio;
    final choices = [
      if (!widget.choices.any((hit) => hit.vodKey == _vod.vodKey)) _vod,
      ...widget.choices,
    ].where((hit) => hit.siteKey != CinemetaService.siteKey).toList();
    final torrentio = hasTorrentio
        ? CupoFocusPill(
            key: const ValueKey('detail_source_torrentio'),
            label: 'Torrentio',
            selected: showTorrentio,
            onSelect: () => setState(() {
              _requestId++;
              _pendingKey = null;
              _selectedTorrentio = true;
              _openedTorrentio = true;
            }),
          )
        : null;
    final matchSubscriptions = _isCinemeta &&
        widget.sourceManager.sites.any((s) => s.enabled && s.searchable);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Text(
              '资源来源',
              style: TextStyle(
                color: CupoColors.textPrimary,
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(width: 10),
            Flexible(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: matchSubscriptions
                    ? SubscriptionMatches(
                        manager: widget.sourceManager,
                        title: _vod,
                        query: widget.searchQuery,
                        leading: torrentio,
                        selectedKey: showTorrentio ? null : _subscription?.vodKey,
                        onSelect: _chooseSubscription,
                      )
                    : Wrap(
                        spacing: 10,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          for (final hit in choices)
                            if (choices.length == 1 && !hasTorrentio)
                              _MetaPill(text: _choiceLabel(hit))
                            else
                              CupoFocusPill(
                                key: ValueKey(hit.vodKey),
                                label: _choiceLabel(hit),
                                selected: !showTorrentio && hit.vodKey == _vod.vodKey,
                                onSelect: () {
                                  if (hit.vodKey != _vod.vodKey) {
                                    widget.onChoose?.call(hit);
                                  } else if (showTorrentio) {
                                    setState(() => _selectedTorrentio = false);
                                  }
                                },
                              ),
                          ?torrentio,
                        ],
                      ),
              ),
            ),
          ],
        ),
        if (_pendingKey != null) const LinearProgressIndicator(),
      ],
    );
  }

  Widget _buildPlaybackRoutes(PlaySource? activeSource) {
    final showTorrentio = _showTorrentio;
    final routes = _routeVod.playSources;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Text(
              '播放线路',
              style: TextStyle(
                color: CupoColors.textPrimary,
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
            if (showTorrentio || routes.isNotEmpty) const SizedBox(width: 10),
            if (showTorrentio)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 4),
                child: _MetaPill(text: 'BT 播放'),
              )
            else if (routes.isNotEmpty)
              Flexible(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      for (final (position, i) in _rankedRoutes(routes).indexed) ...[
                        if (position > 0) const SizedBox(width: 10),
                        CupoFocusPill(
                          key: ValueKey('detail_route_$i'),
                          label: (i == _recommended ? '★ ' : '') +
                              _buildRoutePillLabel(routes[i]) +
                              (_speeds.containsKey(i)
                                  ? ' · ${_speeds[i]!.toStringAsFixed(1)} Mbps'
                                  : '') +
                              (_latencies.containsKey(i)
                                  ? ' · ${_latencies[i]!.inMilliseconds} ms'
                                  : ''),
                          selected: i == _selectedRouteIndex,
                          autoSelectOnFocus: true,
                          onSelect: () => setState(() {
                            _requestId++;
                            _pendingKey = null;
                            _selectedRouteIndex = i;
                            _selectedChunkIndex = 0;
                          }),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            if (!showTorrentio &&
                !_isLoadingDetail &&
                !_isCinemeta &&
                routes.length > 1 &&
                routes.any(directRoute))
              TextButton(
                onPressed: _probe == null ? _measureRoutes : null,
                child: Text(_probe == null ? '直连测速' : '测速中…'),
              ),
            if (!showTorrentio && _isLoadingDetail && routes.isNotEmpty) ...[
              const SizedBox(width: 10),
              const SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: CupoColors.red,
                ),
              ),
            ],
          ],
        ),
        if (widget.sourceManager.torrentioEnabled &&
            (_isCinemeta || _openedTorrentio))
          Visibility(
            key: const ValueKey('detail_torrentio_sources'),
            visible: showTorrentio,
            maintainState: true,
            child: _isLoadingDetail
                ? const Padding(
                    padding: EdgeInsets.symmetric(vertical: 14),
                    child: LinearProgressIndicator(),
                  )
                : TorrentioSources(
                    vod: _vod,
                    manager: widget.sourceManager,
                    searchQuery: widget.searchQuery,
                    active: showTorrentio,
                    onTitleMatched: _isCinemeta
                        ? null
                        : (title) => setState(() => _matchedCinemetaTitle = title),
                  ),
          ),
        if (!showTorrentio && (!_isCinemeta || _subscription != null))
          _buildSubscriptionEpisodes(activeSource),
      ],
    );
  }

  Widget _buildSubscriptionEpisodes(PlaySource? activeSource) {
    if (_isLoadingDetail && _routeVod.playSources.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 28),
        child: Row(
          children: [
            SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(
                strokeWidth: 2.2,
                color: CupoColors.red,
              ),
            ),
            SizedBox(width: 12),
            Text(
              '正在加载片源线路并展开网盘分集...',
              style: TextStyle(color: CupoColors.textSecondary, fontSize: 13.5),
            ),
          ],
        ),
      );
    }

    if (_routeVod.playSources.isEmpty || activeSource == null) {
      final msg = _detailError.isNotEmpty
          ? _detailError
          : '当前站点未解析到可播放线路，可重试加载或点击「搜同名」切换其他站源。';
      return Container(
        key: const ValueKey('detail_empty_error_card'),
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: CupoColors.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: _detailError.isNotEmpty
                ? CupoColors.red.withValues(alpha: 0.45)
                : CupoColors.hairline,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(
                  _detailError.isNotEmpty
                      ? Icons.error_outline_rounded
                      : Icons.info_outline_rounded,
                  color: _detailError.isNotEmpty
                      ? CupoColors.red
                      : CupoColors.textSecondary,
                  size: 20,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    msg,
                    style: const TextStyle(
                      color: CupoColors.textPrimary,
                      fontSize: 13.5,
                      height: 1.45,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              children: [
                CupoTvActionButton(
                  key: const ValueKey('detail_error_retry_btn'),
                  variant: CupoTvActionButtonVariant.primary,
                  icon: Icons.refresh_rounded,
                  label: '重试加载',
                  ensureVisibleOnFocus: true,
                  onPressed: _loadMetadataAndDetail,
                ),
                if (widget.onSearchSameTitle != null)
                  CupoTvActionButton(
                    key: const ValueKey('detail_error_search_same_btn'),
                    variant: CupoTvActionButtonVariant.secondary,
                    icon: Icons.search_rounded,
                    label: '搜同名换源',
                    ensureVisibleOnFocus: true,
                    onPressed: () {
                      final kw = TitleCleaner.cleanTitle(_vod.title);
                      Navigator.of(context).pop();
                      widget.onSearchSameTitle?.call(kw);
                    },
                  ),
              ],
            ),
          ],
        ),
      );
    }

    final needsCloudAuth = _routeNeedsCloudBinding(activeSource);
    final routeLabels = EpisodeRouteLabels(
      activeSource,
      defaultSeason: _defaultSeason,
    );
    final indices = _visibleVideos(activeSource);
    final total = indices.length;
    final has4K = routeLabels.videoIndices.any(
      (i) => episodeQuality(activeSource, i).height >= 2160,
    );
    final useChunks = total > 24;
    final chunkCount = useChunks ? (total / _pageChunkSize).ceil() : 1;
    final safeChunk = _selectedChunkIndex.clamp(0, chunkCount - 1);
    final start = safeChunk * _pageChunkSize;
    final visibleCount =
        useChunks ? (total - start).clamp(0, _pageChunkSize) : total;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (needsCloudAuth) ...[
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: CupoColors.gold.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: CupoColors.gold.withValues(alpha: 0.35)),
            ),
            child: Row(
              children: [
                const Icon(Icons.cloud_outlined, color: CupoColors.gold),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    _bindingPromptForRoute(activeSource),
                    style: const TextStyle(
                      color: CupoColors.textPrimary,
                      fontSize: 13,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                FilledButton(
                  onPressed: () {
                    Navigator.of(context).pop();
                    widget.onOpenCloudSettings?.call();
                  },
                  child: const Text('去扫码绑定'),
                ),
              ],
            ),
          ),
        ],

        if (routeLabels.directoryCount > 0) ...[
          const SizedBox(height: 10),
          OutlinedButton.icon(
            key: const ValueKey('detail_read_directories'),
            icon: const Icon(Icons.folder_open_outlined, size: 18),
            label: Text(
              _isLoadingDetail || identical(_readingDirectories, activeSource)
                  ? '正在读取网盘目录…'
                  : total == 0
                      ? '重试读取网盘目录'
                      : '读取其余网盘目录',
            ),
            onPressed: _isLoadingDetail || _readingDirectories != null
                ? null
                : () => _readDirectories(_routeVod, _selectedRouteIndex),
          ),
        ],

        if (has4K) ...[
          const SizedBox(height: 12),
          Wrap(spacing: 10, children: [
            for (final only4K in [false, true])
              CupoFocusPill(
                label: only4K ? '仅 4K 及以上' : '全部画质',
                selected: (_filteredRoute == activeSource) == only4K,
                onSelect: () => setState(() {
                  _filteredRoute = only4K ? activeSource : null;
                  _selectedChunkIndex = 0;
                }),
              ),
          ]),
        ],
        if (useChunks) ...[
          const SizedBox(height: 14),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(
              children: [
                for (var c = 0; c < chunkCount; c++) ...[
                  if (c > 0) const SizedBox(width: 8),
                  CupoFocusPill(
                    key: ValueKey('detail_chunk_$c'),
                    label:
                        '${c * _pageChunkSize + 1}-${((c + 1) * _pageChunkSize).clamp(1, total)}',
                    selected: c == safeChunk,
                    autoSelectOnFocus: true,
                    fontSize: 12,
                    borderRadius: 8,
                    selectedColor: CupoColors.surfaceElevated,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    onSelect: () {
                      setState(() => _selectedChunkIndex = c);
                    },
                  ),
                ],
              ],
            ),
          ),
        ],

        const SizedBox(height: 14),
        Builder(
          builder: (_) {
            return EpisodeAdaptiveCollection(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: visibleCount,
              isLongTitleMode: routeLabels.hasLongNames,
              shortTileHeight: activeSource.episodes.any(
                (episode) => episode.isExpandedPanFile &&
                    (episode.panFileSizeBytes > 0 || episode.panFileName.isNotEmpty),
              )
                  ? 54
                  : EpisodePickerHelper.minTileHeight,
              itemBuilder: (_, idx, layout) {
                final originalIndex =
                    indices[_reversedOrder ? total - 1 - start - idx : start + idx];
                final isResumedEp = _history != null &&
                    _history!.routeIndex == _selectedRouteIndex &&
                    _history!.episodeIndex == originalIndex;
                final episode = activeSource.episodes[originalIndex];
                final fullName = EpisodePickerHelper.fullTitle(episode);
                final displayLabel = routeLabels.labels[originalIndex];
                final file = episode.isExpandedPanFile
                    ? fileQuality(episode).label : '';
                final fileSize = [
                  if (episode.isExpandedPanFile && episode.panFileSizeBytes > 0)
                    formatBytes(episode.panFileSizeBytes),
                  if (file.isNotEmpty) '标注 $file',
                ].join(' · ');

                return EpisodeInteractiveTile(
                  key: ValueKey('detail_episode_tile_$originalIndex'),
                  fullTitle: fullName,
                  onTap: () => _openPlayer(
                    routeIndex: _selectedRouteIndex,
                    episodeIndex: originalIndex,
                    positionMs: isResumedEp ? _history!.positionMs : 0,
                  ),
                  builder: (_, focused, hovered) => AnimatedContainer(
                    duration: const Duration(milliseconds: 140),
                    constraints: const BoxConstraints(
                      minHeight: EpisodePickerHelper.minTileHeight,
                    ),
                    padding: EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: layout.isLongTitleMode ? 10 : 6,
                    ),
                    decoration: BoxDecoration(
                      color: isResumedEp
                          ? CupoColors.red.withValues(alpha: 0.22)
                          : (focused || hovered
                              ? CupoColors.surfaceElevated
                              : CupoColors.surface),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: focused
                            ? Colors.white
                            : (isResumedEp
                                ? CupoColors.red
                                : (hovered
                                    ? Colors.white.withValues(alpha: 0.35)
                                    : CupoColors.hairline)),
                        width: focused
                            ? (isResumedEp ? 2.4 : 2.0)
                            : (isResumedEp ? 1.3 : 1.0),
                      ),
                      boxShadow: focused
                          ? [
                              BoxShadow(
                                color: Colors.white.withValues(alpha: 0.20),
                                blurRadius: 10,
                              ),
                            ]
                          : const [],
                    ),
                    alignment: layout.isLongTitleMode
                        ? Alignment.centerLeft
                        : Alignment.center,
                    child: Row(
                      mainAxisAlignment: layout.isLongTitleMode
                          ? MainAxisAlignment.start
                          : MainAxisAlignment.center,
                      children: [
                        if (isResumedEp) ...[
                          const Icon(
                            Icons.play_arrow_rounded,
                            size: 16,
                            color: CupoColors.red,
                          ),
                          const SizedBox(width: 4),
                        ],
                        Flexible(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: layout.isLongTitleMode
                                ? CrossAxisAlignment.start
                                : CrossAxisAlignment.center,
                            children: [
                              Text(
                                displayLabel,
                                softWrap: layout.isLongTitleMode,
                                maxLines: layout.maxLines,
                                overflow: TextOverflow.ellipsis,
                                textAlign: layout.isLongTitleMode
                                    ? TextAlign.left
                                    : TextAlign.center,
                                style: TextStyle(
                                  color: isResumedEp || focused
                                      ? Colors.white
                                      : CupoColors.textPrimary,
                                  fontSize: 12.5,
                                  height: layout.isLongTitleMode ? 1.35 : 1.25,
                                  fontWeight: isResumedEp || focused
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                ),
                              ),
                              if (fileSize.isNotEmpty)
                                Text(
                                  fileSize,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: CupoColors.textSecondary,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    fontFeatures: [FontFeature.tabularFigures()],
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            );
          },
        ),
      ],
    );
  }

  /// Formats display string nicely.
}

class _MetaPill extends StatelessWidget {
  const _MetaPill({
    required this.text,
    this.color = CupoColors.textPrimary,
    this.background = const Color(0x991C202B),
  });

  final String text;
  final Color color;
  final Color background;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: CupoColors.hairline),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: color,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
