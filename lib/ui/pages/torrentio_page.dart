import 'dart:async';

import 'package:dio/dio.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/vod_item.dart';
import '../../core/player/bt_stream.dart';
import '../../core/player/torrentio.dart';
import '../../core/sources/source_manager.dart';
import '../../core/utils/title_cleaner.dart';
import 'player_page.dart';

class TorrentioPage extends StatefulWidget {
  const TorrentioPage({super.key, required this.vod, required this.manager});
  final VodItem vod;
  final SourceManager manager;
  @override
  State<TorrentioPage> createState() => _TorrentioPageState();
}

class _TorrentioPageState extends State<TorrentioPage> {
  final dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 20),
    ),
  );
  final manifest = TextEditingController(
    text: 'https://torrentio.strem.fun/manifest.json',
  );
  final season = TextEditingController(text: '1'),
      episode = TextEditingController(text: '1');
  late final query = TextEditingController(
    text: TitleCleaner.cleanTitle(widget.vod.title),
  );
  late bool series = widget.vod.playSources.any((s) => s.episodes.length > 1);
  List<TorrentSource> sources = [];
  List<Map> matches = [];
  String message = '', selected = '';
  bool busy = false;
  BtStream? task;

  @override
  void dispose() {
    dio.close(force: true);
    for (final field in [query, manifest, season, episode]) {
      field.dispose();
    }
    unawaited(task?.close());
    super.dispose();
  }

  void reset() {
    sources = [];
    matches = [];
    message = '';
    selected = '';
  }

  Future<void> search([String? id, String? name]) async {
    final term = query.text.trim();
    if (busy || term.isEmpty) return;
    FocusScope.of(context).unfocus();
    setState(() {
      reset();
      busy = true;
      message = '正在查询…';
    });
    try {
      if (id == null && !RegExp(r'^tt\d+$').hasMatch(term)) {
        final type = series ? 'series' : 'movie';
        final uri = Uri.https(
          'v3-cinemeta.strem.io',
          '/catalog/$type/top/search=$term.json',
        );
        final data = (await dio.getUri<Map>(uri)).data;
        if (!mounted) return;
        matches = (data?['metas'] as List? ?? [])
            .whereType<Map>()
            .where((m) => RegExp(r'^tt\d+$').hasMatch('${m["id"]}'))
            .toList();
        message = matches.isEmpty
            ? '未匹配到影片，请输入英文原名或 IMDb 编号'
            : '请选择影片，核对年份和 IMDb 编号';
        return;
      }
      final s = int.tryParse(season.text) ?? 0,
          e = int.tryParse(episode.text) ?? 0;
      final uri = torrentioUri(
        manifest.text.trim(),
        id ?? term,
        season: series ? s : null,
        episode: series ? e : null,
      );
      final response = await dio.getUri<Map<String, dynamic>>(uri);
      if (!mounted) return;
      sources = TorrentSource.parse(response.data ?? {});
      selected = '${name ?? term}${series ? " S${s}E$e" : ""}';
      message = sources.isEmpty
          ? '未找到 BT 片源，请检查类型、季集或插件配置'
          : '$selected · ${sources.length} 个片源';
    } on ArgumentError {
      message = '请检查 Torrentio 配置地址和季集编号';
    } catch (_) {
      message = '查询失败，请检查网络或稍后重试';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> play(TorrentSource source) async {
    if (busy) return;
    final stream = BtStream();
    setState(() {
      busy = true;
      task = stream;
      message = '正在连接 BT 节点，等待种子信息…';
    });
    try {
      final url = await stream.open(source, series: series);
      if (!mounted || task != stream) return;
      final item = VodItem(
        id: source.hash,
        siteKey: '__torrentio',
        siteName: 'Torrentio',
        title: selected,
        posterUrl: widget.vod.posterUrl,
        playSources: [
          PlaySource(
            name: 'Torrentio',
            episodes: [PlayEpisode(name: selected, url: url)],
          ),
        ],
      );
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) =>
              PlayerPage.vod(sourceManager: widget.manager, vod: item),
        ),
      );
      message = selected;
    } on TimeoutException {
      message = '等待种子信息超时，请换一个片源';
    } on FormatException catch (e) {
      message = e.message;
    } catch (_) {
      if (task == stream) message = 'BT 连接失败，请换源或检查设备是否支持';
    } finally {
      await stream.close();
      if (mounted && task == stream) {
        setState(() {
          busy = false;
          task = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Torrentio · BT 播放')),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: query,
            enabled: !busy,
            onChanged: (_) => setState(reset),
            onSubmitted: (_) => search(),
            decoration: const InputDecoration(labelText: '片名或 IMDb 编号（tt…）'),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(series ? '剧集' : '电影'),
            value: series,
            onChanged: busy
                ? null
                : (v) => setState(() {
                    series = v;
                    reset();
                  }),
          ),
          if (series)
            Row(
              children: [
                for (final field in [season, episode])
                  Expanded(
                    child: TextField(
                      controller: field,
                      enabled: !busy,
                      onChanged: (_) => setState(reset),
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: field == season ? '季' : '集',
                      ),
                    ),
                  ),
              ],
            ),
          ExpansionTile(
            title: const Text('Torrentio 配置'),
            tilePadding: EdgeInsets.zero,
            children: [
              TextField(
                controller: manifest,
                enabled: !busy,
                onChanged: (_) => setState(reset),
                decoration: const InputDecoration(
                  labelText: 'HTTPS manifest.json 地址（仅本次）',
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: busy ? null : () => search(),
            child: const Text('查询片源'),
          ),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Text(
              '查询会将片名发送到 Cinemeta，影片编号发送到 Torrentio。选择片源后将参与 P2P 下载和上传，可能消耗大量流量和存储空间。仅播放已获授权的内容。',
            ),
          ),
          if (busy) const LinearProgressIndicator(),
          Text(message),
          if (task != null)
            TextButton(
              onPressed: () async {
                final current = task;
                await current?.close();
                if (mounted && current == task) {
                  setState(() {
                    task = null;
                    busy = false;
                    message = '已取消';
                  });
                }
              },
              child: const Text('取消连接'),
            ),
          for (final m in matches)
            ListTile(
              title: Text('${m["name"]}'),
              subtitle: Text('${m["releaseInfo"] ?? ""} · ${m["id"]}'),
              onTap: () => search(m['id'], m['name']),
            ),
          for (final source in sources)
            ListTile(
              enabled: !busy,
              leading: const Icon(Icons.play_circle_outline),
              title: Text(source.label),
              onTap: () => play(source),
            ),
        ],
      ),
    ),
  );
}
