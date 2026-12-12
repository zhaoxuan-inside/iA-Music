/// 内置插件 · 封面（builtin.cover）：封面决议链（缓存位→内嵌→同名图→
/// 在线限速）的服务门。在线段的主要目标 = MusicBrainz/CAA/iTunes。
library;

import 'dart:io';

import '../../abstract/media/cover_chain.dart';
import '../../abstract/models/track.dart';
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
  Future<bool> runProbe() async => chain != null;

  /// 决议一首封面（门在批次级由服务先行；此处直通）。
  Future<File?> coverFor(Track track, {bool allowOnline = true}) =>
      chain?.coverFor(track, allowOnline: allowOnline) ?? Future.value(null);
}
