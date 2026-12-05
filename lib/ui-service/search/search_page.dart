/// 搜索页：本地曲库即时分组 + 已启用音频源插件聚合搜索。
///
/// 本地结果即时出现；点「在线来源」再查已登录的插件，结果可直接加入提取队列。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../ui-base/theme/design_tokens.dart';
import '../../abstract/models/playlist.dart';
import '../../abstract/models/track.dart';
import '../collect/collect_state.dart';
import '../shared/diagnostics_state.dart';
import '../library/library_state.dart';
import '../listen/listen_state.dart';
import '../play/playback_state.dart';
import '../playlists/playlist_state.dart';
import '../shared/actions.dart';
import '../collect/link_extract_page.dart';
import '../shared/cover.dart';
import '../detail/detail_page.dart';

import '../plugins/plugins_page.dart';
import '../../ui-base/ui_kit.dart';

/// 在线搜索结果（跨插件统一形状）。
class SearchHit {
  const SearchHit({
    required this.pluginId,
    required this.pluginName,
    required this.url,
    required this.title,
    required this.artist,
    required this.durationSec,
  });

  final String pluginId;
  final String pluginName;
  final String url;
  final String title;
  final String artist;
  final int durationSec;
}

class MusicSearchPage extends ConsumerStatefulWidget {
  const MusicSearchPage({super.key});

  @override
  ConsumerState<MusicSearchPage> createState() => _MusicSearchPageState();
}

class _MusicSearchPageState extends ConsumerState<MusicSearchPage> {
  /// 过滤用查询词（150ms 防抖后才更新——原每按键即时 setState，
  /// 全库 4 张表 × contains 在每次击键同步重跑）。
  String _q = '';
  bool _online = false;
  bool _onlineLoading = false;
  String? _onlineError;
  List<SearchHit> _onlineResults = const [];
  int _onlineToken = 0;
  Timer? _debounce;
  Timer? _onlineDebounce;
  StreamSubscription<Object?>? _onlineSub;

  @override
  void dispose() {
    _debounce?.cancel();
    _onlineDebounce?.cancel();
    // 离开搜索页 → 取消聚合搜索订阅：尚未返回的插件结果直接放弃
    //（不继续上屏，也不再驱动 UI）。
    unawaited(_onlineSub?.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final edge = edgeInsets(context);
    final q = _q.trim().toLowerCase();

    final tracks =
        ref.watch(tracksProvider(TrackSort.title)).value ?? const <Track>[];
    final artists = ref.watch(artistsProvider).value ?? const <ArtistGroup>[];
    final albums = ref.watch(albumsProvider).value ?? const <AlbumGroup>[];
    final pls = ref.watch(playlistListProvider).value ?? const <Playlist>[];

    List<T> hit<T>(Iterable<T> src, bool Function(T) test) =>
        q.isEmpty ? <T>[] : src.where(test).toList();

    final fts = q.isEmpty
        ? const <Track>[]
        : (ref.watch(ftsSearchProvider(q)).value ?? const <Track>[]);
    final hitTracks =
        hit(tracks, (t) => _match(q, [t.title, t.artistDisplay, t.albumDisplay]));
    for (final t in fts) {
      if (!hitTracks.any((x) => x.id == t.id)) {
        hitTracks.add(t);
      }
    }
    final hitArtists = hit(artists, (a) => _match(q, [a.artist]));
    final hitAlbums = hit(albums, (a) => _match(q, [a.album, a.artist]));
    final hitPls = hit(pls, (x) => _match(q, [x.name]));
    final playingId = ref.watch(playbackProvider.select((s) => s.current?.id));
    final favs = ref.watch(favoritesSetProvider).value ?? const <int>{};
    final localEmpty = hitTracks.isEmpty &&
        hitArtists.isEmpty &&
        hitAlbums.isEmpty &&
        hitPls.isEmpty;

    return Scaffold(
      backgroundColor: context.ia.canvas,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(edge.left, IaSpacing.m, edge.right, 0),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      autofocus: true,
                      onChanged: _onQuery,
                      onSubmitted: (_) {
                        if (_online) {
                          unawaited(_searchOnline());
                        }
                      },
                      style: TextStyle(
                          fontSize: 26,
                          fontWeight: IaType.light,
                          letterSpacing: IaType.titleTracking,
                          color: context.ia.textHi),
                      decoration: InputDecoration(
                        hintText: '歌曲 / 艺人 / 专辑 / 歌单',
                        hintStyle: TextStyle(
                            fontSize: 26,
                            fontWeight: IaType.light,
                            letterSpacing: IaType.titleTracking,
                            color: context.ia.textLow),
                        enabledBorder: UnderlineInputBorder(
                            borderSide:
                                BorderSide(color: context.ia.hairlineStrong)),
                        focusedBorder: UnderlineInputBorder(
                            borderSide: BorderSide(
                                color: Theme.of(context)
                                    .extension<IaPalette>()!
                                    .accent)),
                        isDense: true,
                        contentPadding: const EdgeInsets.only(bottom: 10),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: IaSpacing.m),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: edge.left),
              child: Row(
                children: [
                  const ZuneChip(label: '本地曲库', active: true),
                  const SizedBox(width: IaSpacing.s),
                  ZuneChip(
                    label: _online ? '在线来源 · 开' : '在线来源',
                    active: _online,
                    onTap: () {
                      setState(() => _online = !_online);
                      if (_online) {
                        unawaited(_searchOnline());
                      }
                    },
                  ),
                  const Spacer(),
                  InkWell(
                    onTap: () => Navigator.of(context).push(zuneRoute<void>(
                        builder: (_) => const LinkExtractPage())),
                    child: Padding(
                      padding: EdgeInsets.symmetric(vertical: 6),
                      child: Text('从链接提取 ›',
                          style:
                              TextStyle(fontSize: 12.5, color: context.ia.textLow)),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: IaSpacing.m),
            Expanded(
              child: q.isEmpty
                  ? ListView(
                      padding: EdgeInsets.fromLTRB(edge.left, 0, edge.right, 40),
                      children: const [
                        SectionLabel('搜索'),
                      ],
                    )
                  : ListView(
                      padding: EdgeInsets.fromLTRB(edge.left, 0, edge.right, 140),
                      children: [
                        if (_online) ..._onlineSection(),
                        const SectionHead(label: '本地曲库', meta: '即时'),
                        const SizedBox(height: IaSpacing.xs),
                        if (hitArtists.isNotEmpty) ...[
                          const SectionLabel('艺人'),
                          for (final a in hitArtists)
                            _TextRow(
                              text: a.artist,
                              onTap: () => Navigator.of(context).push(
                                  zuneRoute<void>(builder: (_) => DetailPage(
                                      type: DetailType.artist,
                                      id: artistKey(a.artist)))),
                            ),
                        ],
                        if (hitTracks.isNotEmpty) ...[
                          const SizedBox(height: IaSpacing.m),
                          const SectionLabel('歌曲'),
                          for (final t in hitTracks)
                            SongRow(
                              track: t,
                              leading:
                                  CoverArt(track: t, size: IaSpacing.coverSmall),
                              isPlaying: playingId == t.id,
                              isLiked: favs.contains(t.id),
                              missing: t.missing,
                              onTap: () => ref
                                  .read(playbackProvider.notifier)
                                  .playTrack(t, queue: hitTracks),
                              onLongPress: () => showTrackMenu(context, ref, t),
                            ),
                        ],
                        if (hitAlbums.isNotEmpty) ...[
                          const SizedBox(height: IaSpacing.m),
                          const SectionLabel('专辑'),
                          for (final a in hitAlbums)
                            _TextRow(
                              text: '${a.album} · ${a.artist}',
                              onTap: () => Navigator.of(context).push(
                                  zuneRoute<void>(builder: (_) => DetailPage(
                                      type: DetailType.album,
                                      id: albumKey(a.album)))),
                            ),
                        ],
                        if (hitPls.isNotEmpty) ...[
                          const SizedBox(height: IaSpacing.m),
                          const SectionLabel('歌单'),
                          for (final x in hitPls)
                            _TextRow(
                              text: x.name,
                              onTap: () => Navigator.of(context).push(
                                  zuneRoute<void>(builder: (_) => DetailPage(
                                      type: DetailType.playlist,
                                      id: x.id.toString()))),
                            ),
                        ],
                        if (localEmpty)
                          Padding(
                            padding: EdgeInsets.only(top: IaSpacing.m),
                            child: Text('本地曲库没有匹配的结果',
                                style: TextStyle(
                                    fontSize: 14, color: context.ia.textLow)),
                          ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _onlineSection() {
    return [
      const SizedBox(height: IaSpacing.xs),
      SectionHead(
        label: '在线来源',
        meta: _onlineLoading ? '搜索中…' : '已登录的音频源插件',
        trailing: IconButton(
          visualDensity: VisualDensity.compact,
          icon: Icon(Icons.refresh, size: 17, color: context.ia.textLow),
          onPressed: _onlineLoading ? null : _searchOnline,
        ),
      ),
      if (_onlineLoading)
        const Padding(
          padding: EdgeInsets.only(top: IaSpacing.s),
          child: LinearProgressIndicator(minHeight: 2),
        ),
      if (_onlineError != null) ...[
        const SizedBox(height: IaSpacing.s),
        Text(_onlineError!,
            style: TextStyle(fontSize: 13.5, color: context.ia.error)),
        TextButton(
          onPressed: () => Navigator.of(context).push(
              zuneRoute<void>(builder: (_) => const PluginsPage())),
          child: Text('去「插件」管理音频源',
              style: TextStyle(fontSize: 13.5, color: context.ia.textLow)),
        ),
      ],
      for (final r in _onlineResults)
        _OnlineRow(item: r, onTap: () => _enqueueOnline(r)),
      if (!_onlineLoading &&
          _onlineError == null &&
          _onlineResults.isEmpty)
        Padding(
          padding: EdgeInsets.only(top: IaSpacing.s),
          child: Text('在线来源没有结果',
              style: TextStyle(fontSize: 14, color: context.ia.textLow)),
        ),
      const SizedBox(height: IaSpacing.xl),
    ];
  }

  void _onQuery(String v) {
    _debounce?.cancel();
    _onlineDebounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 150), () {
      if (!mounted) {
        return;
      }
      setState(() {
        _q = v;
        _onlineResults = const [];
        _onlineError = null;
      });
    });
    if (_online && v.trim().isNotEmpty) {
      _onlineDebounce = Timer(const Duration(milliseconds: 650), () {
        unawaited(_searchOnline());
      });
    }
  }

  bool _match(String q, List<String> fields) {
    if (q.isEmpty) {
      return false;
    }
    return fields.any((f) => f.toLowerCase().contains(q));
  }

  /// 聚合搜索：**所有已启用插件一起工作**——全部并行发出，谁先回复谁
  /// 先上屏，不等最慢的插件；全部返回（或用户离开页面放弃未返回的）才
  /// 收 loading。插件报错只进诊断日志，不进 UI。
  Future<void> _searchOnline() async {
    final q = _q.trim();
    if (q.isEmpty) {
      if (mounted) {
        setState(() {
          _onlineResults = const [];
          _onlineError = null;
          _onlineLoading = false;
        });
      }
      return;
    }
    final token = ++_onlineToken;
    await _onlineSub?.cancel();
    if (!mounted) {
      return;
    }

    final sources = await ref.read(sourcePluginsProvider.future);
    final handles = await ref.read(sourceHandlesProvider.future);
    if (!mounted || token != _onlineToken) {
      return;
    }
    // 参与面 = 开启 + 站点健康（插件自检）+（无需登录 ∥ 已登录）——
    // 就绪面并行预检（健康检查与沙箱服务门共用缓存，不重复探测）。
    final ready = await Future.wait([
      for (final h in handles) ref.read(sourceReadinessProvider(h.id).future),
    ]);
    if (!mounted || token != _onlineToken) {
      return;
    }
    final participants = [
      for (final (i, h) in handles.indexed)
        if (ready[i].searchable) h,
    ];
    if (participants.isEmpty) {
      setState(() {
        _onlineResults = const [];
        _onlineError = handles.isEmpty
            ? '还没有登录在线来源。可以在「设置 · 收集」登录已安装的音频源插件。'
            : '在线来源全部不可用或未登录——到「设置 · 收集」检查站点健康与登录态。';
        _onlineLoading = false;
      });
      return;
    }

    setState(() {
      _onlineLoading = true;
      _onlineError = null;
    });

    _onlineSub = sources.searchAll(q, only: participants).listen((reply) {
      if (!mounted || token != _onlineToken) {
        unawaited(_onlineSub?.cancel());
        return;
      }
      if (reply.error != null) {
        // 插件报错不进 UI——只进诊断日志（诚实可查，不脏屏幕）
        unawaited(ref
            .read(diagnosticsProvider.notifier)
            .record('在线搜索 · ${reply.pluginName}', reply.error!));
        return;
      }
      setState(() {
        _onlineResults = [
          ..._onlineResults,
          for (final item in reply.items)
            SearchHit(
              pluginId: reply.pluginId,
              pluginName: reply.pluginName,
              url: '${item['url'] ?? ''}',
              title: '${item['title'] ?? ''}',
              artist: '${item['artist'] ?? ''}',
              durationSec: (item['durationSec'] as num?)?.toInt() ?? 0,
            ),
        ];
      });
    }, onDone: () {
      if (mounted && token == _onlineToken) {
        setState(() => _onlineLoading = false);
      }
    }, onError: (Object e) {
      unawaited(ref.read(diagnosticsProvider.notifier).record('在线搜索', e));
      if (mounted && token == _onlineToken) {
        setState(() => _onlineLoading = false);
      }
    });
  }

  /// 在线结果 → 提取队列（真实落库 + 驱动执行器）。
  Future<void> _enqueueOnline(SearchHit r) async {
    if (r.url.isEmpty) {
      return;
    }
    final api = ref.read(collectTasksApiProvider);
    await api.enqueue(r.pluginId, r.url, title: r.title, artist: r.artist);
    unawaited(api.drive());
    if (mounted) {
      showWpToast(context, title: '在线来源', message: '已加入提取队列：${r.title}');
    }
  }
}

class _TextRow extends StatelessWidget {
  const _TextRow({required this.text, required this.onTap});

  final String text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(
              horizontal: IaSpacing.m, vertical: IaSpacing.m),
          decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: context.ia.hairline))),
          child: Text(text,
              style: TextStyle(
                  fontSize: IaType.list, color: context.ia.textHi)),
        ),
      ),
    );
  }
}

class _OnlineRow extends StatelessWidget {
  const _OnlineRow({required this.item, required this.onTap});

  final SearchHit item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = Theme.of(context).extension<IaPalette>()!;
    final source = item.pluginName;
    final title = item.title;
    final author = item.artist;
    final dur = item.durationSec;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(
              horizontal: IaSpacing.m, vertical: IaSpacing.m),
          decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: context.ia.hairline))),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // 来源徽标（聚合搜索多源混排——来源一眼可辨）
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: p.accent.withValues(alpha: 0.14),
                        border: Border.all(
                            color: p.accent.withValues(alpha: 0.55)),
                      ),
                      child: Text(source,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 10.5,
                              height: 1.1,
                              letterSpacing: 0.5,
                              color: p.accent)),
                    ),
                    const SizedBox(height: IaSpacing.xs),
                    Text(title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: IaType.list, color: context.ia.textHi)),
                    const SizedBox(height: IaSpacing.xs),
                    Text('$author · ${formatDuration(dur * 1000)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 13.5, color: context.ia.textLow)),
                  ],
                ),
              ),
              const SizedBox(width: IaSpacing.m),
              Icon(Icons.download_for_offline_outlined,
                  size: 20, color: p.accent),
            ],
          ),
        ),
      ),
    );
  }
}
