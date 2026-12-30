import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:libtorrent_dart/libtorrent_dart.dart';

import 'torrentio.dart';

({int firstPiece, int readyThroughPiece, int scheduledThroughPiece})
btStreamPrebufferWindow({
  required int fileOffset,
  required int fileSize,
  required int pieceLength,
}) {
  final firstPiece = fileOffset ~/ pieceLength;
  int pieceForBytes(int bytes) =>
      (fileOffset + min(bytes, fileSize) - 1) ~/ pieceLength;
  return (
    firstPiece: firstPiece,
    readyThroughPiece: pieceForBytes(512 * 1024),
    scheduledThroughPiece: pieceForBytes(2 * 1024 * 1024),
  );
}

bool btStreamShouldEmitStalledHint(Duration? lastHint, Duration now) =>
    lastHint == null || now - lastHint >= const Duration(seconds: 1);

/// Keep discovery warm, but remove the only active torrent on close.
/// Serve only verified pieces, never paths supplied by a torrent.
class BtStream {
  BtStream({int? cacheBytes})
    : _budget = min(cacheBytes ?? cacheLimit, cacheLimit);
  final int _budget;
  static BtStream? _active;
  static Session? _warm;
  static Timer? _idle;
  static const _mib = 1024 * 1024;
  static final cacheLimit = (Platform.isMacOS ? 512 : 256) * _mib;
  static Directory get _root =>
      Directory('${Directory.systemTemp.path}/cupox-bt-cache');
  static Future<void> cleanCache() async {
    if (_active != null || !await _root.exists()) return;
    if (_active == null) await _root.delete(recursive: true);
  }

  late final TorrentSource _source;
  TorrentHandle? _handle;
  final _reserved = <int>{};
  Future<void>? _rotating;
  void Function(int peers)? onStalled;
  Stopwatch? _stalledHintClock;
  Duration? _lastStalledHintAt;
  int _capacity = 0;
  late TorrentFileEntry _file;

  void _hintStalled(int peers) {
    final callback = onStalled;
    if (callback == null) return;
    final clock = _stalledHintClock ??= Stopwatch()..start();
    final now = clock.elapsed;
    if (!btStreamShouldEmitStalledHint(_lastStalledHintAt, now)) return;
    _lastStalledHintAt = now;
    callback(peers);
  }

  TorrentHandle _attach() {
    _cache = (_root..createSync(recursive: true)).createTempSync('stream-');
    final handle = _handle = _warm!.addTorrentFromTags([
      LibtorrentTagItem.stringValue(
        LibtorrentTag.torMagnetLink,
        _source.playbackMagnet.replaceAll(RegExp(r'&so=\d+'), ''),
      ),
      LibtorrentTagItem.stringValue(LibtorrentTag.torSavePath, _cache!.path),
      LibtorrentTagItem.intValue(LibtorrentTag.torPaused, 1),
      LibtorrentTagItem.intValue(LibtorrentTag.torAutoManaged, 0),
    ]);
    handle.unsetFlags(LibtorrentTorrentFlags.autoManaged);
    handle.setFlags(
      LibtorrentTorrentFlags.uploadMode |
          LibtorrentTorrentFlags.defaultDontDownload,
    );
    handle.resume();
    return handle;
  }

  void _configure(TorrentHandle handle, TorrentFileEntry file) {
    final length = handle.pieceLength;
    // Charge even partial, cancelled and speculative pieces until removal.
    // Leave space for partfile bookkeeping and filesystem rounding.
    _capacity = (_budget - 8 * _mib) ~/ length;
    if (_capacity < 2 || handle.numPieces > 1000000) {
      throw const FormatException('种子分片超出缓存预算，请换源');
    }
    _file = file;
    handle.prioritizePieces(List.filled(handle.numPieces, 0));
    handle.setSequentialDownload(true);
  }

  void _request(TorrentHandle handle, int index, {bool aheadAllowed = true}) {
    if (!_reserved.contains(index) && _reserved.length >= _capacity) {
      throw StateError('缓存已满');
    }
    final first = _reserved.isEmpty;
    _reserved.add(index);
    if (!handle.havePiece(index)) {
      handle.setPiecePriority(index, 7);
      if (!aheadAllowed) handle.setPieceDeadline(index, 0);
    }
    if (first) handle.unsetFlags(LibtorrentTorrentFlags.uploadMode);
    if (!aheadAllowed) return;
    final length = handle.pieceLength;
    final end = (_file.offset + _file.size - 1) ~/ length;
    final ahead = (32 * _mib ~/ length).clamp(1, 128);
    for (
      var n = index + 1;
      n <= min(end, index + ahead) && _reserved.length < _capacity;
      n++
    ) {
      if (_reserved.add(n)) handle.setPiecePriority(n, 4);
    }
  }

  Future<void> _detach() async {
    final handle = _handle;
    for (final read in _reads.values) {
      read.completeError(StateError('缓存已切换'));
    }
    _reads.clear();
    _handle = null;
    if (handle != null) _warm!.removeTorrent(handle, deleteFiles: false);
    _reserved.clear();
    final cache = _cache;
    if (cache != null && await cache.exists()) {
      await cache.delete(recursive: true);
    }
    _cache = null;
  }

  Future<void> _rotate() async {
    await _detach();
    if (_closed) throw StateError('已停止');
    final handle = _attach();
    final clock = Stopwatch()..start();
    while (!_closed) {
      if (clock.elapsed.inSeconds >= 60) throw TimeoutException('重新连接超时');
      if (handle.getStatus().state != 2 && handle.getFiles().isNotEmpty) {
        _configure(handle, _file);
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    throw StateError('已停止');
  }

  HttpServer? _server;
  Directory? _cache;
  Timer? _alerts;
  final _reads = <int, Completer<Uint8List>>{};
  bool _closed = false;

  Future<String> open(
    TorrentSource source, {
    required bool series,
    void Function()? onBuffering,
  }) async {
    if (_closed || _active != null) throw StateError('已有 BT 任务');
    _active = this;
    try {
      if (await _root.exists()) await _root.delete(recursive: true);
      if (_closed) throw StateError('已取消');
      _source = source;
      _idle?.cancel();
      // Completing a small selection must not disconnect the peers we
      // need for the next range.
      final session = _warm ??= (createSession()
        ..setBoolSetting(
          LibtorrentSettingsTag.closeRedundantConnections,
          false,
        ));
      final handle = _attach();
      final clock = Stopwatch()..start();
      while (!_closed) {
        if (clock.elapsed.inSeconds >= 60) throw TimeoutException('获取种子信息超时');
        // libtorrent torrent_status::downloading_metadata.
        const downloadingMetadata = 2;
        final status = handle.getStatus();
        if (clock.elapsed.inSeconds >= 6) _hintStalled(status.numPeers);
        if (_closed) throw StateError('已取消');
        if (status.state != downloadingMetadata) {
          final files = handle.getFiles();
          if (files.isNotEmpty) {
            final videos =
                files
                    .where(
                      (f) =>
                          f.size > 0 &&
                          RegExp(
                            r'\.(mp4|mkv|avi|mov|webm|ts|m4v|m2ts|flv|wmv)$',
                            caseSensitive: false,
                          ).hasMatch(f.path),
                    )
                    .toList()
                  ..sort((a, b) => b.size.compareTo(a.size));
            final chosen = source.fileIndex == null
                ? (series && videos.length > 1 ? null : videos.firstOrNull)
                : videos.where((f) => f.index == source.fileIndex).firstOrNull;
            if (chosen == null) throw const FormatException('无法确定视频文件，请换一个片源');
            _configure(handle, chosen);
            onBuffering?.call();
            await _prebuffer(handle, chosen);
            return await _serve(session, handle, chosen);
          }
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      throw StateError('已取消');
    } catch (_) {
      await close();
      rethrow;
    }
  }

  Future<void> _prebuffer(TorrentHandle handle, TorrentFileEntry file) async {
    if (_closed) throw StateError('已取消');
    const pollInterval = Duration(milliseconds: 100);
    final pieceLength = handle.pieceLength;
    final window = btStreamPrebufferWindow(
      fileOffset: file.offset,
      fileSize: file.size,
      pieceLength: pieceLength,
    );
    final firstPiece = window.firstPiece;
    final lastPiece = window.scheduledThroughPiece;

    for (var piece = firstPiece; piece <= lastPiece; piece++) {
      if (!handle.havePiece(piece)) {
        _request(handle, piece, aheadAllowed: false);
      }
    }

    final clock = Stopwatch()..start();
    while (!_closed) {
      var ready = true;
      for (var piece = firstPiece; piece <= window.readyThroughPiece; piece++) {
        if (!handle.havePiece(piece)) {
          ready = false;
          break;
        }
      }
      if (ready) {
        // Let the decoder probe the container index while its view opens.
        final tail = (file.offset + file.size - 1) ~/ pieceLength;
        if (tail > lastPiece &&
            _reserved.length < _capacity &&
            pieceLength >= 1024 * 1024) {
          _request(handle, tail, aheadAllowed: false);
        }
        return;
      }
      if (clock.elapsed.inSeconds >= 6) {
        _hintStalled(handle.getStatus().numPeers);
      }
      if (clock.elapsed.inSeconds >= 60) {
        throw TimeoutException('等待视频分片超时');
      }
      await Future<void>.delayed(pollInterval);
    }
    throw StateError('已取消');
  }

  Future<String> _serve(
    Session session,
    TorrentHandle handle,
    TorrentFileEntry file,
  ) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    if (_closed) {
      await server.close(force: true);
      throw StateError('已取消');
    }
    _server = server;
    final random = Random.secure();
    final path =
        '/${List.generate(16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, "0")).join()}.${file.path.split(".").last}';
    _alerts = Timer.periodic(const Duration(milliseconds: 25), (_) {
      for (var n = 0; n < 64; n++) {
        final alert = session.popAlertInfo(includePieceData: true);
        if (alert == null) break;
        if (alert.pieceData == null && alert.pieceError == 0) continue;
        final read = _reads.remove(alert.pieceIndex);
        if (alert.pieceError != 0 || alert.pieceData == null) {
          read?.completeError(const FileSystemException('BT 分片读取失败'));
        } else {
          read?.complete(alert.pieceData!);
        }
      }
    });
    final length = handle.pieceLength;
    server.listen((request) => _send(request, path, length, file));
    return 'http://127.0.0.1:${server.port}$path';
  }

  Future<void> _send(
    HttpRequest request,
    String path,
    int length,
    TorrentFileEntry file,
  ) async {
    final out = request.response;
    try {
      if (request.uri.path != path ||
          !['GET', 'HEAD'].contains(request.method)) {
        out.statusCode = 404;
        return;
      }
      final size = file.size;
      var start = 0, end = size - 1;
      final range = request.headers.value('range');
      out.headers.set('Accept-Ranges', 'bytes');
      if (range != null) {
        final m = RegExp(r'^bytes=(\d*)-(\d*)$').firstMatch(range);
        final a = int.tryParse(m?[1] ?? ''), b = int.tryParse(m?[2] ?? '');
        start = a ?? max(0, size - (b ?? 0));
        if (a != null && b != null) end = min(end, b);
        if (start > end || m == null) {
          out.statusCode = 416;
          out.headers.set('Content-Range', 'bytes */$size');
          return;
        }
        out.statusCode = 206;
        out.headers.set('Content-Range', 'bytes $start-$end/$size');
      }
      out.contentLength = end - start + 1;
      out.headers.contentType = ContentType.binary;
      if (request.method == 'HEAD') return;
      var disconnected = false;
      unawaited(
        out.done.then<void>(
          (_) => disconnected = true,
          onError: (Object _) {
            disconnected = true;
          },
        ),
      );
      while (start <= end && !_closed && !disconnected) {
        final absolute = file.offset + start;
        final index = absolute ~/ length;
        while (_rotating != null) {
          await _rotating;
        }
        if (_closed || disconnected) return;
        if (!_reserved.contains(index) && _reserved.length >= _capacity) {
          await (_rotating = _rotate().whenComplete(() => _rotating = null));
        }
        if (_closed) return;
        final handle = _handle!;
        _request(handle, index);
        if (!handle.havePiece(index)) {
          final clock = Stopwatch()..start();
          while (!_closed &&
              !disconnected &&
              handle == _handle &&
              !handle.havePiece(index)) {
            if (clock.elapsed.inSeconds > 60) throw TimeoutException('等待分片超时');
            await Future<void>.delayed(const Duration(milliseconds: 100));
          }
        }
        if (_closed || disconnected || handle != _handle) return;
        final pending = _reads.putIfAbsent(index, () {
          handle.readPiece(index);
          return Completer<Uint8List>();
        });
        final bytes = await pending.future.timeout(
          const Duration(seconds: 10),
          onTimeout: () {
            if (_reads[index] == pending) _reads.remove(index);
            throw TimeoutException('读取分片超时');
          },
        );
        final offset = absolute % length;
        final count = min(bytes.length - offset, end - start + 1);
        if (count <= 0) throw const FormatException();
        out.add(Uint8List.sublistView(bytes, offset, offset + count));
        await out.flush();
        start += count;
      }
    } catch (_) {
      // A seek cancels the previous range. A truncated body also signals
      // a failed read to the player without ever returning unverified data.
      try {
        out.statusCode = 503;
        out.contentLength = 0;
      } catch (_) {}
    } finally {
      try {
        await out.close();
      } catch (_) {}
    }
  }

  Future<void>? _closing;
  Future<void> close() => _closing ??= _stop();

  Future<void> _stop() async {
    _closed = true;
    if (!identical(_active, this)) return;
    _alerts?.cancel();
    for (final read in _reads.values) {
      read.completeError(StateError('已停止'));
    }
    _reads.clear();
    try {
      try {
        await _server?.close(force: true);
      } finally {
        try {
          await _rotating;
        } finally {
          await _detach();
          _idle?.cancel();
          _idle = Timer(const Duration(minutes: 2), () {
            _warm?.close();
            _warm = null;
          });
        }
      }
    } finally {
      if (identical(_active, this)) _active = null;
    }
  }
}
