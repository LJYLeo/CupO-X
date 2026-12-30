import 'package:cupo_x/core/cloud/pan_resolver.dart';
import 'package:cupo_x/core/cloud/quark_drive.dart';
import 'package:cupo_x/core/models/playback_models.dart';
import 'package:cupo_x/core/models/vod_item.dart';
import 'package:cupo_x/core/storage/storage_service.dart';
import 'package:flutter_test/flutter_test.dart';

class _Storage extends StorageService {
  @override
  String get quarkCookie => 'fixture';
}

class _Drive extends QuarkDriveEngine {
  final requests = <String>[];
  bool failPrimary = false;

  @override
  Future<PlayableStream> resolveDirectStream({
    required String pwdId,
    required String passcode,
    required String fid,
    required String shareFidToken,
    required String fileName,
    required String cookie,
    String stoken = '',
    Future<void> Function(String updatedCookie)? onCookieUpdated,
  }) async {
    requests.add('$pwdId/$fid/$shareFidToken/$stoken');
    if (failPrimary && pwdId == 'first') {
      throw const QuarkDriveException('Unavailable share');
    }
    return PlayableStream(url: 'https://example.org/$pwdId');
  }
}

void main() {
  test(
    'Quark only uses backup credentials after primary resolution fails',
    () async {
      PlayEpisode file(String id) => PlayEpisode(
        name: 'video.mkv',
        url: 'https://pan.quark.cn/s/$id',
        panProvider: 'quark',
        panFid: 'fid-$id',
        panFileToken: 'token-$id',
        panStoken: 'stoken-$id',
      );
      final episode = file('first')
          .copyWith(quarkAlternatives: [file('second')]);
      final drive = _Drive();
      final resolver = PanResolver(storage: _Storage(), quarkDrive: drive);
      await resolver.resolvePlayableStream(episode);
      expect(drive.requests, ['first/fid-first/token-first/stoken-first']);
      drive.failPrimary = true;
      drive.requests.clear();
      final stream = await resolver.resolvePlayableStream(episode);
      expect(stream.url, 'https://example.org/second');
      expect(drive.requests, [
        'first/fid-first/token-first/stoken-first',
        'second/fid-second/token-second/stoken-second',
      ]);
      drive.requests.clear();
      await resolver.resolvePlayableStream(episode, forceRefresh: true);
      expect(drive.requests, [
        'first/fid-first/token-first/',
        'second/fid-second/token-second/',
      ]);
    },
  );
}
