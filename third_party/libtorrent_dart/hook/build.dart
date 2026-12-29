import 'dart:io';
import 'package:code_assets/code_assets.dart';
import 'package:crypto/crypto.dart';
import 'package:hooks/hooks.dart';

const digests = {
  "android-arm64-v8a-libtorrent-rasterbar.so":
      "be41185180e57b6fac3a4063c2a34262c1145fd7c9be1931da4efae31f561564",
  "android-armeabi-v7a-libtorrent-rasterbar.so":
      "4365a1684068333024c769f646a3bf1315636c424830a55dfdcd24115546d822",
  "android-x86_64-libtorrent-rasterbar.so":
      "b6fa78c041297d7314ad53f86f7f5ac7269111f58ba096dc4aad8d665eacd82e",
  "ios-libtorrent-rasterbar.a":
      "149292217fb3ada128a167927eed1c6e55884edda1ff63122ee544cb194df3bc",
  "linux-arm64-libtorrent-rasterbar.so":
      "521617001e14f81fbd47d58fef49b0a0ae85c6b9aa02cbe28d185daeda47c2ed",
  "linux-x64-libtorrent-rasterbar.so":
      "8138eb15324b37516f07a80be8cb05570ca5fef41ec1b0488c07562be63a15dc",
  "macos-arm64-libtorrent-rasterbar.dylib":
      "cb9f5241922c20b56548c0f895f2e7f645c655c73413e6c91b1ad3539769b865",
  "macos-x64-libtorrent-rasterbar.dylib":
      "3000cde1fa964f0951f5de47c681c7b97ee4e33597433aa15c9ef7fd6e33ebcc",
  "windows-arm64-torrent-rasterbar.dll":
      "f8d441f5281b2463e215ba1f914f7fbf63ff8f7acfaccc7a308ed1a8187d04cd",
  "windows-x64-torrent-rasterbar.dll":
      "e66e079ede2b99f1e0b8bccdeb5de4efa1d2e89fae93bdec499d48a9f0a62742",
};

void main(List<String> args) => build(args, (input, output) async {
  if (!input.config.buildCodeAssets) return;
  final config = input.config.code;
  final os = config.targetOS;
  final arch = config.targetArchitecture;
  if (os == OS.iOS && config.iOS.targetSdk != IOSSdk.iPhoneOS) return;
  final abi = {
    Architecture.arm64: 'arm64-v8a',
    Architecture.x64: 'x86_64',
    Architecture.arm: 'armeabi-v7a',
  }[arch];
  final name = switch (os) {
    OS.iOS => 'ios-libtorrent-rasterbar.a',
    OS.macOS => 'macos-$arch-libtorrent-rasterbar.dylib',
    OS.android => 'android-$abi-libtorrent-rasterbar.so',
    OS.windows => 'windows-$arch-torrent-rasterbar.dll',
    _ => 'linux-$arch-libtorrent-rasterbar.so',
  };
  final digest = digests[name];
  if (digest == null) throw UnsupportedError(name);
  final file = File.fromUri(input.outputDirectory.resolve(name));
  if (!file.existsSync() ||
      sha256.convert(file.readAsBytesSync()).toString() != digest) {
    final download = await Process.run('curl', [
      '--fail',
      '--location',
      '--silent',
      '--show-error',
      '--retry',
      '2',
      '--max-time',
      '180',
      '--output',
      file.path,
      'https://github.com/SenZmaKi/libtorrent_dart/releases/download/v1.2.1/$name',
    ]);
    if (download.exitCode != 0) {
      throw HttpException('Download $name: ${download.stderr}');
    }
    if (sha256.convert(file.readAsBytesSync()).toString() != digest) {
      throw StateError('Invalid checksum for $name');
    }
  }
  var asset = file.uri;
  // Flutter bundles dynamic libraries only. Link the device archive with the iOS SDK.
  if (os == OS.iOS) {
    asset = input.outputDirectory.resolve('libtorrent.dylib');
    final sdk = await Process.run('xcrun', [
      '--sdk',
      'iphoneos',
      '--show-sdk-path',
    ]);
    final link = await Process.run('xcrun', [
      '--sdk',
      'iphoneos',
      'clang++',
      '-dynamiclib',
      '-target',
      'arm64-apple-ios15.0',
      '-isysroot',
      sdk.stdout.toString().trim(),
      '-Wl,-force_load,${file.path}',
      '-framework',
      'SystemConfiguration',
      '-framework',
      'Security',
      '-framework',
      'CoreFoundation',
      '-lz',
      '-o',
      asset.toFilePath(),
    ]);
    if (link.exitCode != 0) throw StateError(link.stderr.toString());
  }
  output.assets.code.add(
    CodeAsset(
      package: input.packageName,
      name: 'src/libtorrent_dart.dart',
      linkMode: DynamicLoadingBundled(),
      file: asset,
    ),
  );
});
