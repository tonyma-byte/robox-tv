import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'catalog.dart';
import 'core/net/poster_source.dart';

// Only change the size path on a direct, unsigned poster. Keep the photo ID
// and any source-provided request headers intact.
final _smallPoster = RegExp(
  r'^https?://img\d*\.doubanio\.com/view/photo/[sm]_ratio_poster/public/p\d+\.(?:jpg|jpeg|png|webp)$',
);
bool isSmallPoster(String url) =>
    url.contains('/s_ratio_poster/') && _smallPoster.hasMatch(url);

String? largerPoster(String pic) {
  if (!pic.contains('_ratio_poster/') ||
      !_smallPoster.hasMatch(PosterSource.parse(pic).url))
    return null;
  return pic.replaceFirst(RegExp('/[sm]_ratio_poster/'), '/l_ratio_poster/');
}

// Only track keys. Flutter owns all decoded pixels and enforces one byte limit.
class PosterBudget {
  bool lowRam = true;
  final _heroes = <ResizeImageKey>{}, _others = <ResizeImageKey>{};

  void configure(bool low) {
    lowRam = low;
    imageCache
      ..maximumSize = 120
      ..maximumSizeBytes = (low ? 28 : 48) << 20;
  }

  void _use(ResizeImageKey key, bool hero, bool front) {
    final group = hero ? _heroes : _others;
    group.remove(key);
    if (hero && _heroes.length >= (lowRam ? 2 : 4)) {
      imageCache.evict(_heroes.first, includeLive: false);
      _heroes.remove(_heroes.first);
    }
    // Make space from offscreen tail cards before the shared LRU evicts
    // first-row thumbnails. Never pin pixels or interrupt an in-flight load.
    if (!imageCache.containsKey(key)) {
      final room = (hero ? (lowRam ? 5 : 8) : 1) << 20;
      while (_others.isNotEmpty &&
          imageCache.currentSizeBytes + room > imageCache.maximumSizeBytes) {
        final old = _others.first;
        _others.remove(old);
        final state = imageCache.statusForKey(old);
        if (state.keepAlive && !state.live)
          imageCache.evict(old, includeLive: false);
      }
    }
    if (!front) group.add(key);
    if (_others.length > imageCache.maximumSize) _others.remove(_others.first);
  }
}

class PosterImage extends ResizeImage {
  final PosterBudget budget;
  final bool hero, front;
  PosterImage(
    super.imageProvider,
    this.budget, {
    required super.width,
    required super.height,
    required this.hero,
    required this.front,
  }) : super(policy: ResizeImagePolicy.fit);

  Widget waiting(Widget child) {
    final job = CachedPoster._pending[imageProvider];
    return job == null ? child : _WaitingPoster(job, child);
  }

  @override
  void resolveStreamForKey(
    ImageConfiguration configuration,
    ImageStream stream,
    ResizeImageKey key,
    ImageErrorListener handleError,
  ) {
    budget._use(key, hero, front);
    super.resolveStreamForKey(configuration, stream, key, handleError);
  }
}

class CachedPoster extends ImageProvider<CachedPoster> {
  final String url, agent, ref;
  final bool upgrade, prefetch;
  CachedPoster(
    this.url,
    Map<String, String> headers, {
    this.upgrade = false,
    this.prefetch = false,
  }) : agent = headers['User-Agent'] ?? '',
       ref = headers['Referer'] ?? '';
  static final _pending = <CachedPoster, _PosterJob>{};
  static bool _paused = false;
  static bool get paused => _paused;
  static set paused(bool value) {
    if (_paused == value) return;
    _paused = value;
    if (value) cancel(all: true);
  }

  static void cancel({bool all = false}) {
    if (_pending.keys.any((p) => all || p.upgrade)) {
      _pending.removeWhere((p, _) => all || p.upgrade);
      tv.invokeMethod<void>('cancelPosters', all);
    }
  }

  @override
  Future<CachedPoster> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);
  @override
  int get hashCode => Object.hash(url, agent, ref);
  @override
  bool operator ==(Object other) =>
      other is CachedPoster &&
      other.url == url &&
      other.agent == agent &&
      other.ref == ref;
  Future<ui.Codec> _codec(ImageDecoderCallback decode) async {
    if (_paused) throw StateError('海报加载已暂停');
    final job = _pending.putIfAbsent(this, () => _PosterJob(this));
    late final Uint8List bytes;
    try {
      bytes = await job.bytes;
    } finally {
      if (_pending[this] == job) _pending.remove(this);
    }
    return decode(await ui.ImmutableBuffer.fromUint8List(bytes));
  }

  @override
  ImageStreamCompleter loadImage(
    CachedPoster key,
    ImageDecoderCallback decode,
  ) => MultiFrameImageStreamCompleter(codec: key._codec(decode), scale: 1);
}

class _PosterJob {
  static int _next = 0;
  final CachedPoster key;
  final id = ++_next;
  int viewers = 0;
  bool cancelled = false;
  late final bytes = _read();
  _PosterJob(this.key);

  bool get current => CachedPoster._pending[key] == this;
  Future<Uint8List> _read() async {
    for (var attempt = 0; attempt < 2; attempt++) {
      final data = await tv.invokeMethod<Uint8List>('poster', {
        'id': id,
        'url': key.url,
        'agent': key.agent,
        'ref': key.ref,
        'upgrade': key.upgrade,
        if (key.prefetch && viewers == 0) 'prefetch': true,
      });
      if (!current || (cancelled && viewers == 0)) break;
      if (data != null && data.isNotEmpty) return data;
      // Retry a transient miss or a rapid scroll back, never a permanent miss.
      if (attempt != 0 || viewers == 0 || (data == null && !cancelled)) break;
      await Future<void>.delayed(const Duration(milliseconds: 180));
      if (!current || viewers == 0) break;
      cancelled = false;
    }
    throw StateError('海报暂不可用');
  }
}

// The image cache has its own pending listener. Count only mounted placeholders.
class _WaitingPoster extends StatefulWidget {
  final _PosterJob job;
  final Widget child;
  _WaitingPoster(this.job, this.child) : super(key: ObjectKey(job));
  @override
  State<_WaitingPoster> createState() => _WaitingPosterState();
}

class _WaitingPosterState extends State<_WaitingPoster> {
  @override
  void initState() {
    super.initState();
    widget.job.viewers++;
  }

  @override
  void dispose() {
    final job = widget.job;
    if (--job.viewers == 0 && job.current && !job.cancelled) {
      job.cancelled = true;
      tv.invokeMethod<void>('cancelPoster', job.id);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
