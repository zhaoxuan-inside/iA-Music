/// 内置插件 · 封面（builtin.cover）：封面决议链（缓存位→内嵌→同名图→
/// 在线限速）的服务门。在线段的主要目标 = MusicBrainz/CAA/iTunes。
library;

import 'dart:io';

import '../../abstract/models/track.dart';
import '../../abstract/media/cover_chain.dart';
import 'built_in_plugin.dart';

class CoverPlugin extends BuiltInPlugin {
  CoverPlugin({this.chain, super.probeHook})
      : super(
          id: 'builtin.cover',
          name: '封面库',
          capabilities: const ['cover'],
        );

  /// 封面决议链（null = 不跑封面轮）。
  final CoverChain? chain;

  @override
  Future<bool> runProbe() async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    try {
      final req = await client.headUrl(Uri.https('musicbrainz.org'));
      final res = await req.close();
      await res.drain<void>();
      return true;
    } on Object {
      return false;
    } finally {
      client.close();
    }
  }

  /// 决议一首封面（门在批次级由服务先行；此处直通）。
  Future<File?> coverFor(Track track) => chain?.coverFor(track) ?? Future.value(null);
}
