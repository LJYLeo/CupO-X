import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:libtorrent_dart/libtorrent_dart.dart';

import 'torrentio.dart';

/// One session per playback. Read verified pieces through libtorrent, never
/// open paths supplied by a torrent or expose its directory over HTTP.
class BtStream {
  static BtStream? _active;
  Session? _session;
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
      _cache = Directory.systemTemp.createTempSync('cupox-bt-');
      final session = _session = createSession();
      final handle = session.addMagnet(
        magnetUri: source.magnet,
        savePath: _cache!.path,
      );
      final clock = Stopwatch()..start();
      while (!_closed) {
        if (clock.elapsed.inSeconds >= 60) throw TimeoutException('获取种子信息超时');
        // libtorrent torrent_status::downloading_metadata.
        const downloadingMetadata = 2;
        if (handle.getStatus().state != downloadingMetadata) {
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
            handle.prioritizeFiles([
              for (final f in files) f.index == chosen.index ? 4 : 0,
            ]);
            handle.setSequentialDownload(true);
            onBuffering?.call();
            await _prebuffer(handle, chosen);
            return await _serve(session, handle, chosen);
          }
        }
        await Future<void>.delayed(const Duration(milliseconds: 350));
      }
      throw StateError('已取消');
    } catch (_) {
      await close();
      rethrow;
    }
  }

  Future<void> _prebuffer(TorrentHandle handle, TorrentFileEntry file) async {
    if (_closed) throw StateError('已取消');
    const startupBytes = 2 * 1024 * 1024;
    const pollInterval = Duration(milliseconds: 100);
    final pieceLength = handle.pieceLength;
    final firstPiece = file.offset ~/ pieceLength;
    final lastByte = file.offset + min(startupBytes, file.size) - 1;
    final lastPiece = lastByte ~/ pieceLength;
    final pieces = [for (var i = firstPiece; i <= lastPiece; i++) i];

    for (final piece in pieces) {
      if (!handle.havePiece(piece)) {
        handle.setPieceDeadline(piece, (piece - firstPiece) * 25);
      }
    }

    final clock = Stopwatch()..start();
    while (!_closed) {
      if (pieces.every(handle.havePiece)) return;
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
    server.listen((request) => _send(request, path, handle, file));
    return 'http://127.0.0.1:${server.port}$path';
  }

  Future<void> _send(
    HttpRequest request,
    String path,
    TorrentHandle handle,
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
      final length = handle.pieceLength;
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
        if (!handle.havePiece(index)) {
          handle.setPieceDeadline(index, 0);
          final clock = Stopwatch()..start();
          while (!_closed && !disconnected && !handle.havePiece(index)) {
            if (clock.elapsed.inSeconds > 60) throw TimeoutException('等待分片超时');
            await Future<void>.delayed(const Duration(milliseconds: 100));
          }
        }
        if (_closed || disconnected) return;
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
    _alerts?.cancel();
    for (final read in _reads.values) {
      read.completeError(StateError('已停止'));
    }
    _reads.clear();
    try {
      try {
        await _server?.close(force: true);
      } finally {
        _session?.close();
      }
      try {
        await _cache?.delete(recursive: true);
      } on FileSystemException {
        // The OS may already have purged the temporary directory.
      }
    } finally {
      if (identical(_active, this)) _active = null;
    }
  }
}
