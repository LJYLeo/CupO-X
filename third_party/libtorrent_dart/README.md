Dart bindings from [libtorrent_dart 1.2.1](https://pub.dev/packages/libtorrent_dart/versions/1.2.1), BSD-3-Clause, see LICENSE. The unused native_download.dart and development dependencies were omitted.

CupO-X replaces the upstream build hook because Flutter cannot bundle the iOS static archive directly. The hook downloads pinned upstream release assets via curl, checks their SHA-256 digests, and links the iPhone arm64 archive into a dynamic library using Xcode. No precompiled assets are committed. The upstream release has no iOS simulator slice. Other targets use upstream shared libraries.
