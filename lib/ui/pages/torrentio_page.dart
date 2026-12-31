import 'dart:async';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/vod_item.dart';
import '../../core/player/bt_stream.dart';
import '../../core/player/torrentio.dart';
import '../../core/sources/cinemeta_service.dart';
import '../../core/sources/source_manager.dart';
import '../../core/sources/subscription_match.dart';
import '../../core/utils/episode_hint.dart';
import '../../core/utils/media_type.dart';
import '../../core/utils/episode_selection.dart';
import '../../core/utils/title_cleaner.dart';
import '../theme/cupo_theme.dart';
import '../widgets/episode_picker_widgets.dart';
import '../widgets/tv_focusable.dart';
import 'player_page.dart';

/// Torrentio sources for one title, alongside the detail page's other routes.
class TorrentioSources extends StatefulWidget {
  const TorrentioSources({
    super.key,
    required this.vod,
    required this.manager,
    this.searchQuery,
    this.active = true,
    this.onTitleMatched,
    @visibleForTesting this.createBtStream = BtStream.new,
    @visibleForTesting this.buildPlayer,
  });

  final VodItem vod;
  final SourceManager manager;
  final String? searchQuery;
  final bool active;
  final ValueChanged<CinemetaTitle>? onTitleMatched;
  final BtStream Function() createBtStream;
  final Widget Function(
    VodItem vod,
    int initialEpisodeIndex,
    ValueChanged<int>? onRequestEpisodeSource,
    Future<void> Function(int Function())? onChangeSource,
    int initialPositionMs,
  )?
  buildPlayer;

  @override
  State<TorrentioSources> createState() => _TorrentioSourcesState();
}

class _TorrentioSourcesState extends State<TorrentioSources> {
  static final _imdbIdPattern = RegExp(r'^tt[0-9]+$');

  late final TextEditingController _query;
  final _seasonInput = TextEditingController(text: '1');
  final _episodeInput = TextEditingController(text: '1');
  final _episodes = <int, List<CinemetaEpisode>>{};

  CinemetaTitle? _title;
  int? _season;
  CinemetaEpisode? _episode;
  int _episodePage = 0;
  List<CinemetaTitle> _matches = const [];
  bool? _showSeriesMatches;
  List<TorrentSource>? _sources;
  TorrentSource? _playingSource;
  CancelToken? _lookupRequest;
  CancelToken? _streamRequest;
  String _lookupMessage = '';
  String _streamMessage = '';
  String _playMessage = '';
  bool _stalled = false;
  int _lookup = 0;
  bool _lookingUp = false;
  bool _loadingSources = false;
  bool _stopping = false;
  bool _editingMatch = false;
  BtStream? _task;

  bool get _builtIn => widget.vod.siteKey == CinemetaService.siteKey;

  @override
  void initState() {
    super.initState();
    _query = TextEditingController(
      text: _imdbIdPattern.hasMatch(widget.vod.id)
          ? widget.vod.id
          : TitleCleaner.cleanTitle(widget.vod.title),
    );
    unawaited(_resolve());
  }

  @override
  void didUpdateWidget(covariant TorrentioSources oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active && !widget.active) {
      _streamRequest?.cancel();
      _streamRequest = null;
      _loadingSources = false;
      unawaited(_cancelPlayback());
    }
  }

  @override
  void dispose() {
    _lookup++;
    _lookupRequest?.cancel();
    _streamRequest?.cancel();
    unawaited(_task?.close());
    _query.dispose();
    _seasonInput.dispose();
    _episodeInput.dispose();
    super.dispose();
  }

  Future<void> _resolve({CinemetaTitle? selected, bool manual = false}) async {
    _lookupRequest?.cancel();
    final request = _lookupRequest = CancelToken();
    _streamRequest?.cancel();
    _streamRequest = null;
    final revision = ++_lookup;
    final vod = widget.vod;
    final term = _builtIn ? vod.id : _query.text.trim();
    final seriesHint = _builtIn ? vod.typeName == '电视剧' : isSeriesVod(vod);

    Future<CinemetaTitle?> detail(String id, bool series) => widget
        .manager
        .cinemeta
        .detail(id, series: series, cancelToken: request);
    setState(() {
      _lookingUp = true;
      _loadingSources = false;
      _title = null;
      _matches = const [];
      _showSeriesMatches = null;
      _sources = null;
      _playingSource = null;
      _episodes.clear();
      _season = null;
      _episode = null;
      _episodePage = 0;
      _lookupMessage = '';
      _streamMessage = '';
      _playMessage = '';
    });
    try {
      CinemetaTitle? candidate = selected;
      if (candidate == null && _imdbIdPattern.hasMatch(term)) {
        final knownMovie = _builtIn && seriesHint == false;
        final preferSeries = seriesHint == true;
        candidate = knownMovie
            ? CinemetaTitle(
                id: term,
                title: vod.title,
                posterUrl: vod.posterUrl,
                description: vod.content,
                year: vod.year,
                series: false,
              )
            : await detail(term, preferSeries) ??
                  await detail(term, !preferSeries);
      } else if (candidate == null && term.isNotEmpty) {
        final (match, choices) = await _findMatch(
          term,
          manual: manual,
          request: request,
        );
        if (!mounted || revision != _lookup) return;
        candidate = match;
        if (candidate == null) {
          setState(() {
            _matches = choices;
            _lookupMessage = choices.isEmpty
                ? '未找到匹配的电影或剧集。试试原名或 IMDb 编号。'
                : '';
          });
          return;
        }
      }
      if (!mounted || revision != _lookup) return;
      if (candidate == null) {
        setState(() => _lookupMessage = '未找到影片。');
        return;
      }

      if (candidate.series &&
          candidate.episodes.isEmpty &&
          !_imdbIdPattern.hasMatch(term)) {
        candidate = await detail(candidate.id, true) ?? candidate;
      }
      if (!mounted || revision != _lookup) return;
      final title = candidate;
      final grouped = <int, Map<int, CinemetaEpisode>>{};
      final now = DateTime.now();
      for (final episode in title.episodes) {
        if (episode.releasedAt?.isAfter(now) == true) continue;
        grouped.putIfAbsent(episode.season, () => {})[episode.episode] =
            episode;
      }
      setState(() {
        _title = title;
        _editingMatch = false;
        for (final season in grouped.keys.toList()..sort()) {
          _episodes[season] = grouped[season]!.values.toList()
            ..sort((a, b) => a.episode.compareTo(b.episode));
        }
        final history = widget.manager.storage.findWatchHistory(vod.siteKey, vod.id);
        _episode = preferredEpisode(vod, _episodes, history);
        _season = _episode?.season;
        if (_episode != null) {
          _episodePage = _episodes[_season]!.indexOf(_episode!) ~/ _episodesPerPage;
        }
      });
      if (!manual && selected == null) widget.onTitleMatched?.call(title);
    } catch (_) {
      if (mounted && revision == _lookup) {
        setState(() => _lookupMessage = '影片信息加载失败，请重试。');
      }
    } finally {
      if (mounted && revision == _lookup) setState(() => _lookingUp = false);
    }
  }

  Future<(CinemetaTitle?, List<CinemetaTitle>)> _findMatch(
    String term, {
    required bool manual,
    required CancelToken request,
  }) async {
    final vod = widget.vod;
    final prefixes = manual
        ? const <String>[]
        : numberedEpisodePrefixes(vod).toSet().toList();
    final hasEpisodes = prefixes.isNotEmpty;
    final series = manual
        ? null
        : isSeriesVod(vod, hasNumberedEpisodes: hasEpisodes);
    final namedYear = TitleCleaner.extractYear(vod.title);
    final fileYears = prefixes
        .map((prefix) => TitleCleaner.extractYear(prefix.replaceAll('.', ' ')))
        .where((year) => year.isNotEmpty)
        .toSet();
    final explicitYear = namedYear.isNotEmpty
        ? namedYear
        : fileYears.length == 1
        ? fileYears.single
        : '';
    final year = explicitYear.isNotEmpty
        ? explicitYear
        : TitleCleaner.extractYear(vod.year);
    String titleKey(String name) => TitleCleaner.normalizeKey(name);
    final query = widget.searchQuery?.trim() ?? '';
    final queryWithoutType = query
        .replaceFirst(
          RegExp(
            r'\s*(?:电视剧|剧集|电影|连续剧|\btv series|\bseries|\bmovie)\s*$',
            caseSensitive: false,
          ),
          '',
        )
        .trim();
    final relatedQuery =
        titleKey(queryWithoutType).length >= 2 &&
        titleKey(term).startsWith(titleKey(queryWithoutType));
    final fileQueries = <String>{};
    for (final prefix in prefixes) {
      final name = TitleCleaner.cleanTitle(
        prefix.replaceAll(RegExp(r'[._]+'), ' ').trim(),
      );
      if (titleKey(name).length >= 2) fileQueries.add(name);
      if (fileQueries.length == 2) break;
    }
    final identityTerms = {
      term, ...fileQueries,
      if (series == true && subscriptionTitle(term).isNotEmpty) subscriptionTitle(term),
    };
    final queryTerms = <String>{
      ...identityTerms,
      if (!manual && query.isNotEmpty) query,
      if (!manual && hasEpisodes && relatedQuery) queryWithoutType,
    };
    Object? searchError;
    Future<List<CinemetaTitle>> search(String query) => widget.manager
        .searchCinemeta(query, series: series, cancelToken: request)
        .catchError((Object error) {
          searchError = error;
          return <CinemetaTitle>[];
        });
    final results = Map.fromEntries(
      await Future.wait([
        for (final query in queryTerms)
          search(query).then((entries) => MapEntry(query, entries)),
      ]),
    );
    final main = hasEpisodes ? TitleCleaner.seriesTitleFallback(term) : null;
    if (main != null && !request.isCancelled) {
      if (!results.containsKey(main)) {
        results[main] = await search(main);
      }
      identityTerms.add(main);
    }
    final foundByTitle = {
      for (final query in identityTerms)
        for (final item in results[query]!) item.id,
    };
    final candidates = <String, CinemetaTitle>{
      for (final entries in results.values)
        for (final entry in entries) entry.id: entry,
    }.values.toList();
    if (candidates.isEmpty && searchError != null) throw searchError!;
    if (manual) return (null, candidates);

    bool sameYear(CinemetaTitle entry) =>
        TitleCleaner.extractYear(entry.year) == year;
    final yearMatches = candidates.where(sameYear).toList();
    // A scraped start year may belong to another adaptation. With numbered
    // files, keep compatible series, and let explicit title/file years win.
    final List<CinemetaTitle> eligible;
    if (year.isEmpty || ((hasEpisodes || subscriptionTitle(term) != term) && explicitYear.isEmpty)) {
      eligible = candidates;
    } else {
      eligible = yearMatches;
    }
    final titleKeys = identityTerms.map(titleKey).toSet();
    final exact = eligible
        .where((entry) => titleKeys.contains(titleKey(entry.title)))
        .toList();
    final exactYear = exact.where(sameYear).toList();
    if (exactYear.length == 1 && year.isNotEmpty) {
      return (exactYear.single, eligible);
    }
    if (exact.length == 1 && series != null) return (exact.single, eligible);
    final mainMatches = results[main];
    if (exact.isEmpty && mainMatches != null && mainMatches.length == 1) {
      final id = mainMatches.single.id;
      final entry = eligible.where((candidate) => candidate.id == id).firstOrNull;
      if (entry != null) return (entry, eligible);
    }
    if (eligible.length == 1) {
      final entry = eligible.single;
      if ((foundByTitle.contains(entry.id) || relatedQuery) &&
          (hasEpisodes ||
              (series != null && year.isNotEmpty && sameYear(entry)))) {
        return (entry, eligible);
      }
    }
    return (null, eligible);
  }

  bool get _canPlay => widget.active && _task == null && !_stopping;
  static const _episodesPerPage = 20;

  Future<void> _selectEpisode(
    CinemetaEpisode? episode, {
    bool chooseSource = false,
    int minimumRank = 0,
  }) async {
    final title = _title;
    if (!_canPlay || title == null || (title.series && episode == null)) return;
    if (!identical(_episode, episode)) {
      setState(() {
        _episode = episode;
        _season = episode?.season;
        final index = episode == null
            ? 0
            : _episodes[episode.season]?.indexOf(episode) ?? 0;
        _episodePage = index ~/ _episodesPerPage;
        _sources = null;
        _playingSource = null;
        _streamMessage = '';
        _playMessage = '';
      });
    }
    final sources = _sources ?? await _loadSources(title, episode);
    if (!mounted ||
        !_canPlay ||
        _title != title ||
        _episode != episode ||
        sources == null ||
        sources.isEmpty) {
      return;
    }
    final index = chooseSource || sources.first.quality.rank < minimumRank
        ? await _chooseSource(context, sources, current: _playingSource)
        : 0;
    if (!mounted || _title != title || _episode != episode || index == null) {
      return;
    }
    await _play(sources[index]);
  }

  Future<List<TorrentSource>?> _loadSources(
    CinemetaTitle title,
    CinemetaEpisode? episode,
  ) async {
    _streamRequest?.cancel();
    final request = _streamRequest = CancelToken();
    setState(() {
      _loadingSources = true;
      _streamMessage = '';
      _playMessage = '';
    });
    try {
      final sources = await widget.manager.torrentio.streams(
        title.id,
        manifest: widget.manager.torrentioManifest,
        season: episode?.season,
        episode: episode?.episode,
        cancelToken: request,
      );
      if (!mounted || _streamRequest != request) return null;
      setState(() {
        if (sources.isEmpty) {
          _streamMessage = 'Torrentio 暂无$_episodeLabel 的片源。';
        } else {
          _sources = sources;
        }
      });
      return sources;
    } catch (_) {
      if (mounted && _streamRequest == request) {
        setState(() => _streamMessage = 'Torrentio 片源加载失败。');
      }
      return null;
    } finally {
      if (mounted && _streamRequest == request) {
        setState(() => _loadingSources = false);
      }
    }
  }

  Future<void> _play(TorrentSource source, {int resumeMs = 0}) async {
    final title = _title;
    if (!_canPlay || _loadingSources || title == null) return;
    final episodes = <CinemetaEpisode?>[
      for (final season in _episodes.values) ...season,
    ];
    if (episodes.isEmpty) episodes.add(_episode);
    final currentIndex = episodes.indexOf(_episode);
    final sources = _sources!;
    final task = widget.createBtStream();
    int? nextIndex;
    int? nextSource;
    setState(() {
      _task = task;
      _stalled = false;
      _playingSource = source;
      _playMessage = '正在连接 BT 节点，获取种子信息…';
    });
    try {
      task.onStalled = (peers) {
        if (!mounted || _task != task || _stalled) return;
        setState(() {
          _stalled = true;
          _playMessage = peers == 0 ? '暂未连上节点，可继续等待或换源' : '正在等待分片，可继续等待或换源';
        });
      };
      final url = await task.open(
        source,
        series: title.series,
        onBuffering: () {
          if (mounted && _task == task) {
            setState(() {
              _stalled = false;
              _playMessage = '正在预缓冲视频…';
            });
          }
        },
      );
      if (!mounted || _task != task) return;
      final item = VodItem(
        id: title.id,
        siteKey: '__torrentio',
        siteName: 'Torrentio',
        title: title.title,
        posterUrl: title.posterUrl.isEmpty
            ? widget.vod.posterUrl
            : title.posterUrl,
        playSources: [
          PlaySource(
            name: 'Torrentio',
            episodes: [
              for (final (index, episode) in episodes.indexed)
                PlayEpisode(
                  name: episode == null
                      ? title.title
                      : 'S${episode.season}E${episode.episode}',
                  url: index == currentIndex ? url : '',
                ),
            ],
          ),
        ],
      );
      final next = await Navigator.of(context)
          .push<({int? episode, int? source, int positionMs})>(
            MaterialPageRoute<({int? episode, int? source, int positionMs})>(
              builder: (playerContext) {
                final ValueChanged<int>? requestEpisode = episodes.length > 1
                    ? (index) {
                        if (ModalRoute.of(playerContext)?.isCurrent == true) {
                          Navigator.of(playerContext)
                              .pop((episode: index, source: null, positionMs: 0));
                        }
                      }
                    : null;
                Future<void> changeSource(int Function() readPositionMs) async {
                  final index = await _chooseSource(
                    playerContext,
                    sources,
                    current: source,
                  );
                  if (index != null &&
                      sources[index] != source &&
                      playerContext.mounted &&
                      ModalRoute.of(playerContext)?.isCurrent == true) {
                    Navigator.of(playerContext)
                        .pop((episode: null, source: index, positionMs: readPositionMs()));
                  }
                }

                final change = sources.length > 1 ? changeSource : null;
                return widget.buildPlayer?.call(
                      item,
                      currentIndex,
                      requestEpisode,
                      change,
                      resumeMs,
                    ) ??
                    PlayerPage.vod(
                      sourceManager: widget.manager,
                      vod: item,
                      initialEpisodeIndex: currentIndex,
                      initialPositionMs: resumeMs,
                      onRequestEpisodeSource: requestEpisode,
                      onChangePlaybackSource: change,
                    );
              },
            ),
          );
      nextIndex = next?.episode;
      nextSource = next?.source;
      resumeMs = next?.positionMs ?? 0;
      if (mounted && _task == task) setState(() => _playMessage = '');
    } on TimeoutException catch (e) {
      if (mounted && _task == task) {
        setState(() => _playMessage = '${e.message}，请重试或换源。');
      }
    } on FormatException catch (e) {
      if (mounted && _task == task) setState(() => _playMessage = e.message);
    } catch (_) {
      if (mounted && _task == task) {
        setState(() => _playMessage = 'BT 播放启动失败，请重试或换源。');
      }
    } finally {
      await task.close();
      if (mounted && _task == task) {
        setState(() => _task = null);
        if (nextIndex != null) {
          unawaited(_selectEpisode(episodes[nextIndex], minimumRank: source.quality.rank));
        } else if (nextSource != null) {
          unawaited(_play(sources[nextSource], resumeMs: resumeMs));
        }
      }
    }
  }

  Future<void> _switchWhileWaiting() async {
    final episode = _episode;
    final title = _title;
    await _cancelPlayback();
    if (mounted && title == _title && episode == _episode && _canPlay) {
      await _selectEpisode(episode, chooseSource: true);
    }
  }

  Future<void> _cancelPlayback() async {
    final task = _task;
    if (task == null) return;
    setState(() {
      _task = null;
      _playMessage = '';
      _stopping = true;
    });
    try {
      await task.close();
    } finally {
      if (mounted) setState(() => _stopping = false);
    }
  }

  String get _episodeLabel {
    final episode = _episode;
    return episode == null ? '正片' : _episodeCode(episode);
  }

  String _episodeCode(CinemetaEpisode episode) =>
      formatSeasonEpisode(episode.season, episode.episode);

  Future<int?> _chooseSource(
    BuildContext context,
    List<TorrentSource> sources, {
    TorrentSource? current,
  }) {
    final all = sources.asMap().keys.toList();
    final uhd = all.where((i) => sources[i].quality.height >= 2160).toList();
    var only4K = false;
    return showDialog<int>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) {
          final visible = only4K ? uhd : all;
          return AlertDialog(
            title: Wrap(
              spacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('$_episodeLabel · 片源'),
                if (uhd.isNotEmpty)
                  TextButton(
                    onPressed: () => update(() => only4K = !only4K),
                    child: Text(only4K ? '显示全部' : '仅 4K 及以上 (${uhd.length})'),
                  ),
              ],
            ),
            content: SizedBox(
              width: 520,
              height: (sources.length * 72.0).clamp(
                0.0,
                MediaQuery.sizeOf(context).height * 0.42,
              ),
              child: ListView.builder(
                key: ValueKey(only4K),
                itemCount: visible.length,
                itemBuilder: (_, position) {
                  final index = visible[position];
                  final source = sources[index];
                  final fileName = source.fileName;
                  return ListTile(
                    autofocus:
                        current == source || (current == null && index == 0),
                    leading: Icon(
                      current == source
                          ? Icons.play_circle_filled
                          : Icons.play_circle_outline,
                    ),
                    title: Text(source.label),
                    subtitle:
                        index == 0 ||
                            fileName != null ||
                            source.quality.label.isNotEmpty
                        ? Text(
                            [
                              if (index == 0) '默认片源',
                              if (source.quality.label.isNotEmpty)
                                '标注 ${source.quality.label}',
                              ?fileName,
                            ].join('\n'),
                          )
                        : null,
                    selected: current == source,
                    onTap: () => Navigator.of(context).pop(index),
                  );
                },
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('取消'),
              ),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final busy = _lookingUp || !_canPlay;
    final hasMovies = _matches.any((entry) => !entry.series);
    final hasSeries = _matches.any((entry) => entry.series);
    final showTypePicker = hasMovies && hasSeries;
    final visibleMatches = showTypePicker
        ? _matches.where((entry) => entry.series == _showSeriesMatches)
        : _matches;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_lookingUp || _loadingSources || _task != null)
          const LinearProgressIndicator(),
        if (_lookupMessage.isNotEmpty) ...[
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(_lookupMessage),
            trailing: _builtIn
                ? TextButton(
                    onPressed: busy ? null : _resolve,
                    child: const Text('重试'),
                  )
                : null,
          ),
        ],
        if (!_builtIn && (_title == null || _editingMatch) && !_lookingUp)
          TextField(
            controller: _query,
            onSubmitted: (_) => _resolve(manual: true),
            decoration: InputDecoration(
              labelText: '片名或 IMDb 编号',
              suffixIcon: IconButton(
                icon: const Icon(Icons.search),
                tooltip: '匹配影片',
                onPressed: () => _resolve(manual: true),
              ),
            ),
          ),
        if (showTypePicker) ...[
          const SizedBox(height: 12),
          if (_showSeriesMatches == null) const Text('选择要匹配的类型'),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Wrap(
              spacing: 8,
              children: [
                for (final series in [false, true])
                  CupoFocusPill(
                    label: series ? '剧集' : '电影',
                    selected: _showSeriesMatches == series,
                    onSelect: () => setState(() => _showSeriesMatches = series),
                  ),
              ],
            ),
          ),
        ],
        for (final match in visibleMatches)
          ListTile(
            enabled: !busy,
            title: Text(match.title),
            subtitle: Text('${match.year} · ${match.series ? '剧集' : '电影'}'),
            onTap: () => _resolve(selected: match),
          ),
        if (_title != null && !_editingMatch) ...[
          if (!_builtIn)
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${_title!.title} · ${_title!.year} · ${_title!.series ? '剧集' : '电影'}',
                  ),
                ),
                TextButton(
                  onPressed: busy || _loadingSources
                      ? null
                      : () => setState(() => _editingMatch = true),
                  child: const Text('重新匹配'),
                ),
              ],
            ),
          _buildEpisodePicker(busy),
          if (!_title!.series || _episode != null)
            Row(
              children: [
                Expanded(
                  child: Text(
                    _playingSource == null
                        ? '$_episodeLabel · 默认片源'
                        : '$_episodeLabel · ${_playingSource!.label.split('\n').first}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                TextButton(
                  onPressed: busy || _loadingSources
                      ? null
                      : () => _selectEpisode(_episode, chooseSource: true),
                  child: Text(_sources?.length == 1 ? '查看片源' : '换片源'),
                ),
              ],
            ),
          const Text(
            'Torrentio 使用 P2P 播放，会产生上传流量。',
            style: TextStyle(color: CupoColors.textSecondary, fontSize: 12),
          ),
        ],
        if (_editingMatch && _title != null)
          TextButton(
            onPressed: () => setState(() => _editingMatch = false),
            child: const Text('返回分集'),
          ),
        if (_streamMessage.isNotEmpty)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(_streamMessage),
          ),
        if (_playMessage.isNotEmpty)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(_playMessage),
            trailing: _task == null
                ? null
                : Row(mainAxisSize: MainAxisSize.min, children: [
                    if (_stalled && (_sources?.length ?? 0) > 1)
                      TextButton(onPressed: _switchWhileWaiting, child: const Text('换源')),
                    TextButton(onPressed: _cancelPlayback, child: const Text('取消')),
                  ]),
          ),
      ],
    );
  }

  Widget _buildEpisodePicker(bool busy) {
    if (_title!.series && _episodes.isEmpty) {
      if (_title!.episodes.isNotEmpty) return const Text('暂无已播剧集。');
      return Row(
        children: [
          for (final (controller, label) in [
            (_seasonInput, '季'),
            (_episodeInput, '集'),
          ])
            Expanded(
              child: TextField(
                controller: controller,
                enabled: !busy,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(labelText: label),
              ),
            ),
          TextButton(
            onPressed: busy
                ? null
                : () {
                    final season = int.tryParse(_seasonInput.text.trim()) ?? 0;
                    final episode =
                        int.tryParse(_episodeInput.text.trim()) ?? 0;
                    if (season < 1 || episode < 1) {
                      setState(() => _streamMessage = '请输入有效的季和集。');
                      return;
                    }
                    unawaited(
                      _selectEpisode(
                        CinemetaEpisode(
                          season: season,
                          episode: episode,
                          title: '第 $episode 集',
                        ),
                      ),
                    );
                  },
            child: const Text('播放'),
          ),
        ],
      );
    }
    final episodes = _title!.series
        ? _episodes[_season]!
        : const <CinemetaEpisode?>[null];
    final start = _episodePage * _episodesPerPage;
    final end = (start + _episodesPerPage).clamp(0, episodes.length);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_episodes.length > 1)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final season in _episodes.keys)
                  CupoFocusPill(
                    label: '第 $season 季',
                    selected: season == _season,
                    onSelect: () {
                      if (busy || season == _season) return;
                      _streamRequest?.cancel();
                      _streamRequest = null;
                      setState(() {
                        _season = season;
                        _episode = _episodes[season]!.first;
                        _episodePage = 0;
                        _sources = null;
                        _playingSource = null;
                        _loadingSources = false;
                        _streamMessage = '';
                        _playMessage = '';
                      });
                    },
                  ),
              ],
            ),
          ),
        if (episodes.length > _episodesPerPage)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (
                  var first = 0;
                  first < episodes.length;
                  first += _episodesPerPage
                )
                  CupoFocusPill(
                    label:
                        '${episodes[first]!.episode}–${episodes[(first + _episodesPerPage).clamp(1, episodes.length) - 1]!.episode}',
                    selected: first == start,
                    onSelect: () => setState(
                      () => _episodePage = first ~/ _episodesPerPage,
                    ),
                  ),
              ],
            ),
          ),
        EpisodeAdaptiveCollection(
          itemCount: end - start,
          isLongTitleMode: false,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemBuilder: (_, index, _) {
            final episode = episodes[start + index];
            final label = episode == null ? '播放正片' : _episodeCode(episode);
            final selected = identical(_episode, episode);
            return EpisodeInteractiveTile(
              key: ValueKey('cinemeta_episode_$label'),
              fullTitle: episode == null
                  ? _title!.title
                  : '$label · ${episode.title}',
              onTap: () {
                if (!busy) unawaited(_selectEpisode(episode));
              },
              builder: (_, focused, hovered) => AnimatedContainer(
                duration: const Duration(milliseconds: 140),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: focused || hovered
                      ? CupoColors.surfaceElevated
                      : CupoColors.surface,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: focused
                        ? Colors.white
                        : selected
                        ? CupoColors.red
                        : CupoColors.hairline,
                    width: focused ? 2 : 1,
                  ),
                ),
                child: Text(label),
              ),
            );
          },
        ),
      ],
    );
  }
}
