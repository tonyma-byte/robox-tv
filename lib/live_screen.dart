part of 'main.dart';

const _liveColumns = 3;

extension LiveScreen on TvState {
  void setLiveSources(List<LiveSource> sources, {required bool standalone}) {
    live.bind(sources, standalone: standalone);
    if (standalone) {
      hasIndependent = true;
      // 独立直播订阅不替换点播站、收藏和搜索结果。
      go(livePage);
      refresh();
    }
  }

  void ensureLive() {
    unawaited(
      live.ensure(() {
        if (screen == Screen.browse && page == livePage) refresh();
      }),
    );
  }

  bool handleLiveKey(String k) {
    if (live.playing) {
      _livePlayerKey(k);
      return true;
    }
    if (screen != Screen.browse ||
        page != livePage ||
        topFocus ||
        k == 'search')
      return false;
    final (dx, dy) = direction(k);
    final ok = k == 'ok';
    if (k == 'back' || (live.zone == LiveZone.sources && dy < 0)) {
      topFocus = true;
      live.zone = LiveZone.sources;
    } else if (live.sources.isEmpty) {
      if (ok) {
        screen = Screen.source;
        siteRow = 0;
        input(true);
      }
    } else if (live.zone == LiveZone.sources) {
      if (dx != 0) {
        live.selectSource((live.source + dx).clamp(0, live.sources.length - 1));
      } else if (ok && live.error.isNotEmpty) {
        unawaited(live.retry(refresh));
      } else if ((dy > 0 || ok) && live.groups.isNotEmpty) {
        live.zone = LiveZone.groups;
      }
    } else if (live.zone == LiveZone.groups) {
      if (dy < 0 && live.group == 0) {
        live.zone = LiveZone.sources;
      } else if (dy != 0) {
        final to = (live.group + dy).clamp(0, live.groups.length - 1);
        if (live.group != to) {
          live.group = to;
          live.channel = 0;
        }
      } else if (ok || dx > 0) {
        live.zone = LiveZone.channels;
      }
    } else {
      final index = live.channel;
      final count = live.channels.length;
      if (ok) {
        _playLive();
        return true;
      } else if (dx < 0 && index % _liveColumns == 0) {
        live.zone = LiveZone.groups;
      } else if (dy < 0 && index < _liveColumns) {
        live.zone = LiveZone.sources;
      } else if (dy != 0) {
        if (dy < 0 || (index ~/ _liveColumns + 1) * _liveColumns < count) {
          live.channel = math.min(index + dy * _liveColumns, count - 1);
        }
      } else if (dx < 0 ||
          (dx > 0 && index % _liveColumns != _liveColumns - 1)) {
        live.channel = math.min(index + dx, count - 1);
      }
    }
    refresh();
    return true;
  }

  void _playLive({int lineIndex = 0}) {
    live.startLine(lineIndex);
    _openLive();
  }

  void _watchLive() {
    watch?.cancel();
    if (!running || !opening) return;
    final id = token;
    watch = Timer(const Duration(seconds: 18), () {
      if (id == token && live.playing && active && running && !modal) {
        _liveFailure();
      }
    });
  }

  void _openLive({bool forceHls = false}) async {
    stop();
    screen = Screen.player;
    live.playing = true;
    final stream = live.current.lines[live.line];
    live.hls = forceHls || stream.url.toLowerCase().contains('.m3u8');
    final id = token;
    controls = time = duration = 0;
    warning = hint = '';
    opening = running = chrome = true;
    refresh();
    _watchLive();
    try {
      await tv.invokeMethod('open', {
        'id': id,
        'url': stream.url,
        'headers': stream.headers,
        'preview': false,
        'at': 0,
        'live': true,
        'hls': live.hls,
      });
      if (token == id && (!running || !active))
        tv.invokeMethod('playing', false);
    } catch (_) {
      if (id == token && live.playing) _liveFailure();
    }
  }

  void _liveFailure({bool unknownFormat = false}) {
    if (running && active && !modal) {
      // 动态入口（含 .php）也可能返回 HLS。首帧前格式识别失败只重试一次。
      if (unknownFormat && !live.hls && !rendered) {
        _openLive(forceHls: true);
        return;
      }
      if (live.nextLine()) {
        _openLive();
        return;
      }
    }
    stop();
    running = false;
    chrome = true;
    warning = '频道暂时无法播放';
    refresh();
  }

  void liveEvent(MethodCall call) {
    final x = call.arguments;
    switch (call.method) {
      case 'ready':
        texture = x[1];
        if (rendered) {
          opening = false;
          watch?.cancel();
        }
        aspect = x[3] > 0 ? x[2] / x[3] : 16 / 9;
        show();
      case 'render':
        rendered = true;
        opening = texture == -1;
        if (!opening) watch?.cancel();
      case 'paused':
        running = false;
        watch?.cancel();
        show();
      case 'failed':
        _liveFailure(
          unknownFormat:
              x is! List || x.last.toString().startsWith('ERROR_CODE_PARSING_'),
        );
        return;
      case 'end':
        _liveFailure();
        return;
      default:
        // 直播不写入点播历史，也不处理点播进度。
        return;
    }
    refresh();
  }

  void _livePlayerKey(String k) {
    if (k == 'back' || k == 'stop') {
      stop();
      running = live.playing = false;
      screen = Screen.browse;
      live.zone = LiveZone.channels;
      warning = '';
      refresh();
    } else if (const [
      'right',
      'rightDown',
      'left',
      'prev',
      'next',
    ].contains(k)) {
      final count = live.channels.length;
      if (count < 2) return;
      final step = k == 'left' || k == 'prev' ? -1 : 1;
      live.channel = (live.channel + step) % count;
      _playLive();
    } else if (k == 'up' || k == 'down') {
      final lines = live.current.lines.length;
      if (lines > 1) {
        _playLive(lineIndex: (live.line + (k == 'up' ? -1 : 1)) % lines);
      } else {
        show();
        refresh();
      }
    } else if (const ['ok', 'toggle', 'play', 'pause'].contains(k)) {
      if (warning.isNotEmpty) {
        if (k != 'pause') _playLive(lineIndex: live.line);
      } else {
        pause(k == 'play' || (k != 'pause' && !running));
        _watchLive();
      }
    }
  }

  Widget liveScreen() {
    if (live.sources.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.live_tv, size: 44, color: Colors.white),
            const SizedBox(height: 17),
            t('暂无直播频道', 24, weight: 7),
            const SizedBox(height: 25),
            SizedBox(
              width: 210,
              height: 46,
              child: tile(
                !topFocus,
                t('添加订阅', 17, color: topFocus ? Colors.white : ink, weight: 7),
              ),
            ),
          ],
        ),
      );
    }
    final groups = live.groups.keys.toList();
    final channels = live.channels;
    final slots = math.min(live.sources.length, 6);
    final stride = slots == 6 ? 145.0 : 174.0;
    final start = math.max(
      0,
      math.min(live.source - 2, live.sources.length - slots),
    );
    final first = math.max(0, math.min(live.group - 2, groups.length - 6));
    final rowStart =
        math.max(
          0,
          math.min(
            live.channel ~/ _liveColumns - 2,
            (channels.length / _liveColumns).ceil() - 6,
          ),
        ) *
        _liveColumns;
    final error = live.error;
    Widget choice(String text, bool selected, LiveZone area) {
      final focused =
          !topFocus && error.isEmpty && live.zone == area && selected;
      return tile(
        focused,
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: t(
            text,
            15.5,
            weight: selected ? 7 : 5,
            color: focused ? ink : Colors.white,
          ),
        ),
        selected: selected,
        radius: 8,
      );
    }

    return Stack(
      children: [
        at(51, 89, t('直播源', 17, weight: 7), w: 150),
        at(
          498,
          91,
          t(
            '可用 ${live.available}/${live.sourceCount}'
            '${live.pending > 0 ? '   ·   连接中 ${live.pending}' : ''}',
            14,
            color: dim,
            align: TextAlign.right,
          ),
          w: 410,
        ),
        for (int i = start; i < start + slots; i++)
          at(
            51 + stride * (i - start),
            119,
            choice(live.sources[i].name, live.source == i, LiveZone.sources),
            w: stride - 12,
            h: 41,
          ),
        if (error.isNotEmpty)
          topFocus ? Center(child: t(error, 17, color: pale)) : retry(error)
        else if (groups.isEmpty)
          Center(child: loader())
        else ...[
          at(51, 184, t('频道分组', 16, weight: 7)),
          at(
            275,
            184,
            t(
              '${live.groupName}    ·    ${channels.length} 个频道',
              16,
              weight: 7,
            ),
            w: 347,
          ),
          at(
            626,
            185,
            t('来源  ${live.origin}', 14, color: dim, align: TextAlign.right),
            w: 282,
          ),
          for (int i = first; i < math.min(first + 6, groups.length); i++)
            at(
              51,
              215 + (i - first) * 46.0,
              choice(groups[i], i == live.group, LiveZone.groups),
              w: 198,
              h: 39,
            ),
          for (
            int i = rowStart;
            i < math.min(rowStart + 6 * _liveColumns, channels.length);
            i++
          )
            at(
              275 + i % _liveColumns * 215.0,
              215 + (i - rowStart) ~/ _liveColumns * 46.0,
              choice(channels[i].name, i == live.channel, LiveZone.channels),
              w: 203,
              h: 39,
            ),
        ],
      ],
    );
  }

  Widget livePlayer() {
    final channel = live.current;
    return playerSurface([
      if (chrome) ...[
        at(
          51,
          34,
          t('${live.origin}    ·    ${live.groupName}', 16, color: pale),
          w: 850,
        ),
        at(
          51,
          channel.lines.length > 1 ? 400 : 440,
          t(channel.name, 29, weight: 7),
          w: 850,
        ),
        if (channel.lines.length > 1)
          at(
            51,
            450,
            t('线路 ${live.line + 1}/${channel.lines.length}', 16, color: pale),
          ),
      ],
    ]);
  }
}
