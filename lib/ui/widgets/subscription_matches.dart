import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/models/playback_models.dart';
import '../../core/models/vod_item.dart';
import '../../core/sources/source_manager.dart';
import '../../core/sources/subscription_match.dart';
import '../../core/utils/title_cleaner.dart';

class SubscriptionMatches extends StatefulWidget {
  const SubscriptionMatches({
    super.key,
    required this.manager,
    required this.title,
    required this.onSelect,
    this.query,
    this.selectedKey,
  });
  final SourceManager manager;
  final VodItem title;
  final String? query;
  final String? selectedKey;
  final ValueChanged<VodItem> onSelect;
  @override
  State<SubscriptionMatches> createState() => _SubscriptionMatchesState();
}

class _SubscriptionMatchesState extends State<SubscriptionMatches> {
  final _matches = <String, (VodItem, SubscriptionMatch)>{};
  StreamSubscription<SearchChunk>? _search;
  bool _loading = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _start();
  }

  void _start() {
    _loading = true;
    _failed = false;
    final title = subscriptionTitle(widget.title.title);
    final alias = subscriptionTitle(widget.query ?? '');
    final terms = [
      title,
      if (alias.length >= 2 &&
          TitleCleaner.normalizeKey(alias) != TitleCleaner.normalizeKey(title))
        alias,
    ];
    // Sequential queries share the existing search concurrency budget.
    _search = Stream.fromIterable(terms)
        .asyncExpand((term) => widget.manager.aggregateSearch(term))
        .listen(
          (chunk) {
            if (!mounted || chunk.completed) return;
            if (chunk.error.isNotEmpty) _failed = true;
            for (final item in chunk.items) {
              final match = subscriptionMatch(widget.title, item, query: alias);
              if (match != null) _matches[item.vodKey] = (item, match);
            }
            if (chunk.items.isNotEmpty) setState(() {});
          },
          onError: (Object _) {
            _failed = true;
          },
          onDone: () {
            if (mounted) setState(() => _loading = false);
          },
        );
  }

  @override
  void dispose() {
    unawaited(_search?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Wrap(
        spacing: 8,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            _loading
                ? '正在匹配订阅…'
                : _matches.isEmpty
                ? '订阅未匹配到同名影片'
                : '订阅片源',
          ),
          for (final level in SubscriptionMatch.values)
            for (final (item, match) in _matches.values)
              if (match == level)
                OutlinedButton(
                  key: ValueKey('subscription_${item.vodKey}'),
                  onPressed: () => widget.onSelect(item),
                  child: Text(
                    [
                      if (widget.selectedKey == item.vodKey) '当前',
                      if (match == SubscriptionMatch.candidate) '待核对',
                      item.siteName,
                      if (item.year.isNotEmpty) item.year,
                      item.title,
                    ].join(' · '),
                  ),
                ),
          if (!_loading && _failed)
            TextButton(
              onPressed: () => setState(_start),
              child: const Text('部分站源失败，重试'),
            ),
        ],
      ),
    );
  }
}
