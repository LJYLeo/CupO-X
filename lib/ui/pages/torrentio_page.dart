import 'dart:async';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/vod_item.dart';
import '../../core/player/bt_stream.dart';
import '../../core/player/torrentio.dart';
import '../../core/sources/cinemeta_service.dart';
import '../../core/sources/source_manager.dart';
import '../../core/utils/title_cleaner.dart';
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
    @visibleForTesting this.createBtStream = BtStream.new,
    @visibleForTesting this.buildPlayer,
  });

  final VodItem vod;
  final SourceManager manager;
  final String? searchQuery;
  final bool active;
  final BtStream Function() createBtStream;
  final Widget Function(
    VodItem vod,
    int initialEpisodeIndex,
    ValueChanged<int>? onRequestEpisodeSource,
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
  int? _episode;
  List<CinemetaTitle> _matches = const [];
  bool? _showSeriesMatches;
  List<TorrentSource> _sources = const [];
  CancelToken? _lookupRequest;
  CancelToken? _streamRequest;
  String _lookupMessage = '';
  String _streamMessage = '';
  String _playMessage = '';
  int _lookup = 0;
  bool _lookingUp = false;
  bool _loadingSources = false;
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
    if (oldWidget.active && !widget.active && _task != null) {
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
    final parsedTitle = TitleCleaner.parse(vod.title, vod.year);
    final hasSeriesHint =
        parsedTitle.season.isNotEmpty ||
        RegExp(r'电视剧|剧集|连续剧|电视动画|迷你剧|短剧').hasMatch(vod.typeName) ||
        RegExp(r'(?:第|全|更新至?\s*第?)\s*\d+\s*集').hasMatch(vod.remarks);
    final hasMovieHint = vod.typeName.contains('电影');
    final bool? seriesHint = hasSeriesHint
        ? true
        : hasMovieHint
        ? false
        : null;
    bool matchesIdentity(CinemetaTitle entry) =>
        (seriesHint == null || entry.series == seriesHint) &&
        (parsedTitle.year.isEmpty || entry.year.startsWith(parsedTitle.year));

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
      _sources = const [];
      _episodes.clear();
      _season = null;
      _episode = null;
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
        Future<List<CinemetaTitle>> search(String query) => widget.manager
            .searchCinemeta(query, cancelToken: request);
        final results = (await search(term)).where(matchesIdentity).toList();
        if (!mounted || revision != _lookup) return;
        final titleKey = SourceManager.posterLookupKey(parsedTitle.cleanTitle);
        final exact = results.where(
          (entry) => SourceManager.posterLookupKey(entry.title) == titleKey,
        );
        if (!manual &&
            exact.length == 1 &&
            parsedTitle.year.isNotEmpty &&
            seriesHint != null) {
          candidate = exact.single;
        } else {
          final originalQuery = widget.searchQuery?.trim() ?? '';
          if (term == parsedTitle.cleanTitle &&
              originalQuery.isNotEmpty &&
              originalQuery.toLowerCase() != term.toLowerCase()) {
            try {
              final typesFound = results.map((entry) => entry.series).toSet();
              final seen = results.map((entry) => entry.id).toSet();
              final fallback = await search(originalQuery);
              results.addAll(fallback.where(
                (entry) =>
                    !typesFound.contains(entry.series) &&
                    matchesIdentity(entry) &&
                    seen.add(entry.id),
              ));
            } catch (_) {
              if (results.isEmpty) rethrow;
            }
          }
          if (!mounted || revision != _lookup) return;
          setState(() {
            _matches = results;
            _lookupMessage = results.isEmpty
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
        for (final season in grouped.keys.toList()..sort()) {
          _episodes[season] = grouped[season]!.values.toList()
            ..sort((a, b) => a.episode.compareTo(b.episode));
        }
        _season = _episodes.keys.firstOrNull;
        _episode = _episodes[_season]?.first.episode;
      });
      if (!title.series || _episode != null) unawaited(_loadSources());
    } catch (_) {
      if (mounted && revision == _lookup) {
        setState(() => _lookupMessage = '影片信息加载失败，请重试。');
      }
    } finally {
      if (mounted && revision == _lookup) setState(() => _lookingUp = false);
    }
  }

  Future<void> _loadSources() async {
    final title = _title;
    if (title == null) return;
    final season = _season;
    final episode = _episode;
    if (title.series && (season == null || episode == null)) return;
    _streamRequest?.cancel();
    final request = _streamRequest = CancelToken();
    setState(() {
      _loadingSources = true;
      _sources = const [];
      _streamMessage = '';
      _playMessage = '';
    });
    try {
      final sources = await widget.manager.torrentio.streams(
        title.id,
        manifest: widget.manager.torrentioManifest,
        season: season,
        episode: episode,
        cancelToken: request,
      );
      if (!mounted || _streamRequest != request) return;
      setState(() {
        _sources = sources;
        if (sources.isEmpty) _streamMessage = 'Torrentio 暂无此影片或剧集的 BT 片源。';
      });
    } catch (_) {
      if (mounted && _streamRequest == request) {
        setState(() => _streamMessage = 'Torrentio 片源加载失败。');
      }
    } finally {
      if (mounted && _streamRequest == request) {
        setState(() => _loadingSources = false);
      }
    }
  }

  Future<void> _play(TorrentSource source) async {
    final title = _title;
    if (!widget.active || _task != null || _loadingSources || title == null) {
      return;
    }
    final current = (_season, _episode);
    final episodes = <(int?, int?)>[
      for (final season in _episodes.values)
        for (final episode in season) (episode.season, episode.episode),
    ];
    if (episodes.isEmpty) episodes.add(current);
    final currentIndex = episodes.indexOf(current);
    final task = widget.createBtStream();
    int? nextIndex;
    setState(() {
      _task = task;
      _playMessage = '正在连接 BT 节点，获取种子信息…';
    });
    try {
      final url = await task.open(
        source,
        series: title.series,
        onBuffering: () {
          if (mounted && _task == task) {
            setState(() => _playMessage = '正在预缓冲视频…');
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
              for (final (index, (season, episode)) in episodes.indexed)
                PlayEpisode(
                  name: title.series ? 'S${season}E$episode' : title.title,
                  url: index == currentIndex ? url : '',
                ),
            ],
          ),
        ],
      );
      nextIndex = await Navigator.of(context).push<int>(
        MaterialPageRoute<int>(
          builder: (playerContext) {
            final ValueChanged<int>? requestSource = episodes.length > 1
                ? (index) {
                    if (ModalRoute.of(playerContext)?.isCurrent == true) {
                      Navigator.of(playerContext).pop(index);
                    }
                  }
                : null;
            return widget.buildPlayer?.call(
                  item,
                  currentIndex,
                  requestSource,
                ) ??
                PlayerPage.vod(
                  sourceManager: widget.manager,
                  vod: item,
                  initialEpisodeIndex: currentIndex,
                  onRequestEpisodeSource: requestSource,
                );
          },
        ),
      );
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
          final (season, episode) = episodes[nextIndex];
          _season = season;
          _episode = episode;
          unawaited(_loadSources());
        }
      }
    }
  }

  Future<void> _cancelPlayback() async {
    final task = _task;
    if (task == null) return;
    setState(() {
      _task = null;
      _playMessage = '';
    });
    await task.close();
  }

  @override
  Widget build(BuildContext context) {
    final busy = _lookingUp || _task != null;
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
        if (!_builtIn && _title == null && !_lookingUp)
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
          if (_showSeriesMatches == null)
            const Text('选择要匹配的类型'),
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
        if (_title?.series == true) _buildEpisodePicker(busy),
        if (!_builtIn && _title != null)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: busy ? null : () => _resolve(manual: true),
              child: Text('${_title!.title} · 重新匹配'),
            ),
          ),
        if (_streamMessage.isNotEmpty)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(_streamMessage),
            trailing: TextButton(
              onPressed: busy ? null : _loadSources,
              child: const Text('重试'),
            ),
          ),
        if (_playMessage.isNotEmpty)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(_playMessage),
            trailing: _task == null
                ? null
                : TextButton(
                    onPressed: _cancelPlayback,
                    child: const Text('取消'),
                  ),
          ),
        if (_sources.isNotEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Text('播放会参与 P2P 下载和上传。请使用已获授权的片源。'),
          ),
        for (final source in _sources)
          ListTile(
            enabled: !busy,
            leading: const Icon(Icons.play_circle_outline),
            title: Text(source.label),
            onTap: () => _play(source),
          ),
      ],
    );
  }

  Widget _buildEpisodePicker(bool busy) {
    if (_episodes.isEmpty) {
      if (_title!.episodes.isNotEmpty) {
        return const Text('暂无已播剧集。');
      }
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
                    _season = season;
                    _episode = episode;
                    unawaited(_loadSources());
                  },
            child: const Text('查询'),
          ),
        ],
      );
    }
    return Wrap(
      spacing: 16,
      children: [
        DropdownButton<int>(
          value: _season,
          items: [
            for (final season in _episodes.keys)
              DropdownMenuItem(value: season, child: Text('第 $season 季')),
          ],
          onChanged: busy
              ? null
              : (season) {
                  if (season == null || season == _season) return;
                  _season = season;
                  _episode = _episodes[season]!.first.episode;
                  unawaited(_loadSources());
                },
        ),
        DropdownButton<int>(
          value: _episode,
          items: [
            for (final episode in _episodes[_season]!)
              DropdownMenuItem(
                value: episode.episode,
                child: Text('第 ${episode.episode} 集'),
              ),
          ],
          onChanged: busy
              ? null
              : (episode) {
                  if (episode == null || episode == _episode) return;
                  _episode = episode;
                  unawaited(_loadSources());
                },
        ),
      ],
    );
  }
}
