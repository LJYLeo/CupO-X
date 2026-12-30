import 'dart:io';

import 'package:cupo_x/core/models/site_config.dart';
import 'package:cupo_x/core/models/vod_item.dart';
import 'package:cupo_x/core/sources/cms_source_engine.dart';
import 'package:cupo_x/core/sources/source_manager.dart';
import 'package:cupo_x/core/storage/storage_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Search extends CmsSourceEngine {
  final calls = <String>[];
  final failures = {'a', 'b'};
  @override
  Future<List<VodItem>> search(
    SiteConfig site,
    String keyword, {
    int page = 1,
  }) async {
    calls.add(site.key);
    if (failures.contains(site.key)) throw const SocketException('offline');
    return [];
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('outages do not suppress sites, isolated failures cool down, explicit search recovers', () async {
    SharedPreferences.setMockInitialValues({});
    final dir = await Directory.systemTemp.createTemp('search-test');
    addTearDown(() => dir.delete(recursive: true));
    final storage = StorageService(supportDirectory: dir);
    await storage.init();
    final sites = [
      for (final key in ['a', 'b'])
        SiteConfig(
          key: key,
          name: key,
          type: SiteType.cmsJson,
          apiUrl: 'https://$key.example/api',
        ),
    ];
    await storage.saveSites(sites);
    final cms = _Search();
    final manager = SourceManager(storage: storage, cmsEngine: cms);
    addTearDown(manager.dispose);
    await manager.init();
    Future<List<String>> search({List<SiteConfig>? override}) async {
      cms.calls.clear();
      await manager
          .aggregateSearch('sample', concurrency: 1, sitesOverride: override)
          .drain<void>();
      return [...cms.calls];
    }

    for (var i = 0; i < 3; i++) {
      expect(await search(), ['a', 'b']);
    }
    cms.failures.remove('b');
    expect(await search(), ['a', 'b']);
    expect(await search(), ['b', 'a']);
    expect(await search(), ['b', 'a']);
    expect(await search(), ['b']);
    cms.failures.clear();
    expect(await search(override: [sites.first]), ['a']);
    expect(await search(), ['a', 'b']);
  });
}
