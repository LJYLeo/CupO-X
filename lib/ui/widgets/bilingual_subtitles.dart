import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

import '../../core/player/opencc_t2s.dart';
import '../../core/player/subtitle_alignment.dart';

/// One layout for both authored subtitles and aligned text tracks.
class BilingualCaption extends StatelessWidget {
  const BilingualCaption({
    super.key,
    required this.text,
    required this.scale,
    required this.margin,
    required this.controls,
    this.converter,
  });
  final String text;
  final double scale, margin;
  final bool controls;
  final OpenCcT2s? converter;

  @override
  Widget build(BuildContext context) {
    final en = <String>[], zh = <String>[];
    final seen = <String>{};
    for (final raw in text.split('\n')) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      final chinese = RegExp(r'[\u3400-\u9fff]').hasMatch(line);
      final clean = chinese && converter != null
          ? converter!.convert(line)
          : line;
      if (seen.add(clean.replaceAll(RegExp(r'\s+'), ' ').toLowerCase())) {
        (chinese ? zh : en).add(clean);
      }
    }
    return IgnorePointer(
      child: LayoutBuilder(
        builder: (context, bounds) {
          final h = bounds.maxHeight;
          final size =
              (math.min(bounds.maxWidth / 46, h / 24)).clamp(15.0, 38.0) *
              scale *
              .74;
          final bottom = math.min(
            h * .42,
            math.max(margin, controls ? 116.0 : h * .065),
          );
          Widget caption(List<String> lines, bool primary) => Text(
            lines.join('\n'),
            textAlign: TextAlign.center,
            textScaler: TextScaler.noScaling,
            style: TextStyle(
              color: primary
                  ? const Color(0xFFFFF9ED)
                  : const Color(0xFFFFD477),
              fontSize: size * (primary ? 1 : .84),
              fontWeight: primary ? FontWeight.w600 : FontWeight.w500,
              height: 1.2,
              shadows: const [
                Shadow(
                  color: Colors.black,
                  blurRadius: 3,
                  offset: Offset(0, 1),
                ),
                Shadow(color: Colors.black, blurRadius: 6),
                Shadow(color: Colors.black, blurRadius: 2),
              ],
            ),
          );
          return Align(
            alignment: Alignment.bottomCenter,
            child: AnimatedPadding(
              duration: const Duration(milliseconds: 160),
              curve: Curves.easeOut,
              padding: EdgeInsets.only(
                bottom: bottom,
                left: bounds.maxWidth * .05,
                right: bounds.maxWidth * .05,
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: SizedBox(
                  width: bounds.maxWidth * .9,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (en.isNotEmpty) caption(en, true),
                      if (en.isNotEmpty && zh.isNotEmpty)
                        SizedBox(height: size * .16),
                      if (zh.isNotEmpty) caption(zh, false),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// mpv exposes the original cue times even when sub-delay is negative.
/// Read both tracks slightly ahead and release the pair on the video clock.
/// The buffer is bounded and never opens a second video stream.
class BilingualSubtitles extends StatefulWidget {
  const BilingualSubtitles({
    super.key,
    required this.player,
    required this.paired,
    required this.scale,
    required this.margin,
    required this.controls,
    required this.delay,
    this.converter,
  });
  final Player player;
  final bool paired, controls;
  final double scale, margin, delay;
  final OpenCcT2s? converter;
  static const lead = 2.4;
  @override
  State<BilingualSubtitles> createState() => _BilingualSubtitlesState();
}

class _BilingualSubtitlesState extends State<BilingualSubtitles> {
  final _tracks = [<TimedLine>[], <TimedLine>[]];
  List<TimedLine> _merged = [];
  late final StreamSubscription<List<String>> _text;
  StreamSubscription<Duration>? _clock;
  Timer? _batch;
  int _generation = 0;
  String _shown = '';
  int _last = 0;
  bool _untimed = false;
  int _missingTimes = 0;

  @override
  void initState() {
    super.initState();
    _text = widget.player.stream.subtitle.listen((_) => _queue());
    if (widget.paired) _clock = widget.player.stream.position.listen(_tick);
    _last = widget.player.state.position.inMilliseconds;
    _queue();
  }

  void _queue() {
    _batch?.cancel();
    final generation = ++_generation;
    _batch = Timer(const Duration(milliseconds: 22), () => _read(generation));
  }

  void _display(String value) {
    if (mounted && _shown != value) setState(() => _shown = value);
  }

  Future<void> _read(int generation) async {
    if (!mounted) return;
    final player = widget.player;
    final texts = player.state.subtitle;
    if (!widget.paired) {
      _display(texts.firstOrNull ?? '');
      return;
    }
    final native = player.platform;
    if (native is! NativePlayer) return;
    try {
      final times = await Future.wait([
        for (final prefix in ['', 'secondary-'])
          for (final key in ['sub-start', 'sub-end', 'sub-text'])
            native.getProperty('$prefix$key'),
      ]);
      if (!mounted || generation != _generation) return;
      var changed = false;
      for (var i = 0; i < 2; i++) {
        final text = times[i * 3 + 2].trim();
        if (text.isEmpty) continue;
        final start = double.tryParse(times[i * 3]),
            end = double.tryParse(times[i * 3 + 1]);
        if (start == null ||
            end == null ||
            !start.isFinite ||
            !end.isFinite ||
            end <= start) {
          // A seek may briefly expose the previous text without its times.
          if (!_untimed && ++_missingTimes < 4) {
            _queue();
            return;
          }
          if (!_untimed) {
            _untimed = true;
            await native.setProperty('sub-delay', widget.delay.toString());
          }
          break;
        }
        final line = (
          start: (start * 1000).round(),
          end: (end * 1000).round(),
          text: text,
        );
        final track = _tracks[i];
        if (track.contains(line)) continue;
        track.removeWhere((old) => old.start == line.start);
        track.add(line);
        track.sort((a, b) => a.start.compareTo(b.start));
        if (track.length > 24) track.removeAt(0);
        changed = true;
      }
      if (!mounted || generation != _generation) return;
      if (_untimed) {
        _display(texts.join('\n'));
        return;
      }
      _missingTimes = 0;
      if (changed) _merged = alignBilingual(_tracks[0], _tracks[1]);
      _render();
    } catch (_) {
      if (mounted && generation == _generation) _display(texts.join('\n'));
    }
  }

  void _tick(Duration position) {
    final ms = position.inMilliseconds;
    if ((ms - _last).abs() > 1800 || ms < _last - 350) {
      for (final track in _tracks) {
        track.clear();
      }
      _merged = [];
      _queue();
    }
    _last = ms;
    _render();
  }

  void _render() {
    if (_untimed) return;
    final now = _last - (widget.delay * 1000).round();
    final active = _merged.lastWhere(
      (c) => c.start <= now && now < c.end,
      orElse: () => (start: 0, end: 0, text: ''),
    );
    _display(active.text);
  }

  @override
  void didUpdateWidget(BilingualSubtitles oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.delay != widget.delay && widget.paired) {
      if (_untimed && widget.player.platform is NativePlayer) {
        unawaited(
          (widget.player.platform as NativePlayer).setProperty(
            'sub-delay',
            widget.delay.toString(),
          ),
        );
      }
      _queue();
    }
  }

  @override
  void dispose() {
    _batch?.cancel();
    _text.cancel();
    _clock?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => BilingualCaption(
    text: _shown,
    scale: widget.scale,
    margin: widget.margin,
    controls: widget.controls,
    converter: widget.converter,
  );
}
