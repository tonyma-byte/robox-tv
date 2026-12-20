part of 'main.dart';

Widget t(
  String s,
  double size, {
  Color color = Colors.white,
  int weight = 4,
  int lines = 1,
  double spacing = 0,
  double height = 1.25,
  TextAlign align = TextAlign.left,
}) => Text(
  s,
  maxLines: lines,
  overflow: TextOverflow.ellipsis,
  textAlign: align,
  style: TextStyle(
    fontFamily: 'sans-serif',
    fontFamilyFallback: const ['Noto Sans CJK SC', 'sans-serif'],
    fontWeight: FontWeight.values[weight - 1],
    color: color,
    fontSize: size,
    height: height,
    letterSpacing: spacing,
  ),
);
Widget at(double x, double y, Widget child, {double? w, double? h}) =>
    Positioned(left: x, top: y, width: w, height: h, child: child);
Widget fade(List<Color> colors, {bool vertical = false, List<double>? stops}) =>
    DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: vertical ? Alignment.topCenter : Alignment.centerLeft,
          end: vertical ? Alignment.bottomCenter : Alignment.centerRight,
          colors: colors,
          stops: stops,
        ),
      ),
    );
const clear = Color(0x00080809);
const posterHeight = 161.0;
const pale = Color(0xffd3d3d7);
String clockText(int ms) {
  int sec = math.max(0, ms ~/ 1000);
  String dd(int v) => v.toString().padLeft(2, '0');
  return '${sec >= 3600 ? "${sec ~/ 3600}:" : ""}${dd(sec ~/ 60 % 60)}:${dd(sec % 60)}';
}

Widget mark() => t('robox', 27, weight: 9, spacing: -1.15, color: red);
Widget tile(
  bool focus,
  Widget child, {
  bool selected = false,
  double radius = 6,
}) => AnimatedContainer(
  duration: const Duration(milliseconds: 100),
  decoration: BoxDecoration(
    color: focus
        ? Colors.white
        : selected
        ? const Color(0xff4c191e)
        : const Color(0xff1b1b1e),
    borderRadius: BorderRadius.circular(radius),
    border: Border.all(
      width: 1.6,
      color: focus
          ? Colors.white
          : selected
          ? red
          : clear,
    ),
  ),
  alignment: Alignment.center,
  child: child,
);
Widget loader() => const SizedBox.square(
  dimension: 25,
  child: CircularProgressIndicator(color: red, strokeWidth: 2.5),
);

Widget actionPill(String label, bool focused) => SizedBox(
  width: 166,
  height: 42,
  child: tile(
    focused,
    t(label, 16, weight: 6, color: focused ? ink : Colors.white),
    radius: 21,
  ),
);

Widget retry(String message) => Center(
  child: Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      t(message, 18, color: pale),
      const SizedBox(height: 16),
      actionPill('重试', true),
    ],
  ),
);

extension TvScreen on TvState {
  Widget feedbackPill() {
    final fast = screen == Screen.player && speed > 1;
    final label = fast
        ? '$speed×'
        : hintScreen == screen
        ? hint
        : '';
    final icon = fast ? Icons.fast_forward_rounded : hintIcon;
    return Positioned(
      left: 220,
      right: 220,
      top: switch (screen) {
        Screen.detail => 157,
        Screen.player => 86,
        Screen.browse when onFeature => 92,
        Screen.browse when page == 0 && query => 448,
        Screen.browse => 68,
        _ => 452,
      },
      child: IgnorePointer(
        child: Center(
          child: AnimatedSwitcher(
            key: ValueKey(screen),
            duration: const Duration(milliseconds: 140),
            switchInCurve: Curves.easeOut,
            // Only the latest message is visible, even during a fade-out.
            layoutBuilder: (current, old) =>
                current ?? old.lastOrNull ?? const SizedBox.shrink(),
            child: label.isEmpty
                ? null
                : Container(
                    key: const ValueKey('tv-toast'),
                    padding: const EdgeInsets.fromLTRB(14, 9, 18, 9),
                    decoration: const ShapeDecoration(
                      color: Color(0xf019191c),
                      shape: StadiumBorder(
                        side: BorderSide(color: Colors.white12),
                      ),
                      shadows: [
                        BoxShadow(color: Colors.black26, blurRadius: 12),
                      ],
                    ),
                    child: Semantics(
                      liveRegion: true,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            icon,
                            color: icon == Icons.error_outline_rounded
                                ? const Color(0xffff575d)
                                : Colors.white,
                            size: 20,
                          ),
                          const SizedBox(width: 7),
                          Flexible(child: t(label, 15, weight: 6)),
                        ],
                      ),
                    ),
                  ),
          ),
        ),
      ),
    );
  }

  Widget layout() => Stack(
    fit: StackFit.expand,
    children: [
      switch (screen) {
        Screen.browse =>
          folders.isNotEmpty || page == 0
              ? searchScreen()
              : page == livePage
              ? liveScreen()
              : page == settingsPage
              ? settingsScreen()
              : browse(),
        Screen.detail => episodes(),
        Screen.player => live.playing ? livePlayer() : player(),
        Screen.source => sources(),
        Screen.about => about(),
        Screen.shelves => shelfSettingsView(),
      },
      if (screen == Screen.browse) navigation(),
      if (screen == Screen.browse && busy && page != 0)
        at(808, 34, loader(), w: 22, h: 22),
      feedbackPill(),
    ],
  );

  Widget navigation() {
    const x = [232.0, 279.0, 361.0, 443.0, 525.0, 641.0, 886.0];
    const size = [40.0, 76.0, 76.0, 76.0, 110.0, 76.0, 40.0];
    return Stack(
      children: [
        if (home && page > 1 && row == 0)
          at(
            0,
            0,
            fade([const Color(0xc9080809), clear], vertical: true),
            w: 960,
            h: 88,
          ),
        at(
          25,
          16,
          const ColorFiltered(
            // Preserve RGB and derive opacity from red contrast against the neutral tile.
            // dart format off
            colorFilter: ColorFilter.matrix([
              1,  0, 0, 0,   0,
              0,  1, 0, 0,   0,
              0,  0, 1, 0,   0,
              2, -2, 0, 0, -24,
            ]),
            // dart format on
            child: Image(
              image: AssetImage(
                'android/app/src/main/res/drawable-xhdpi/icon.png',
              ),
              width: 39,
              height: 39,
              semanticLabel: 'robox',
            ),
          ),
        ),
        for (int i = 0; i < nav.length; i++)
          at(
            x[i],
            16,
            Container(
              key: page == i ? const ValueKey('nav-pill') : ValueKey('nav-$i'),
              decoration: BoxDecoration(
                color: page != i
                    ? clear
                    : topFocus
                    ? Colors.white
                    : const Color(0x42ffffff),
                borderRadius: BorderRadius.circular(24),
              ),
              alignment: Alignment.center,
              child: i == 0 || i == settingsPage
                  ? Icon(
                      icons[i],
                      size: i == 0 ? 20 : 22,
                      color: page == i && topFocus ? ink : Colors.white,
                    )
                  : t(
                      nav[i],
                      15.5,
                      weight: page == i ? 7 : 5,
                      color: page == i && topFocus ? ink : Colors.white,
                    ),
            ),
            w: size[i],
            h: 39,
          ),
      ],
    );
  }

  PosterImage posterImage(
    PosterSource src, {
    bool big = false,
    bool landscape = true,
    bool relayed = false,
    bool upgrade = false,
    bool prefetch = false,
    bool front = false,
  }) {
    final physical = View.of(context).physicalSize.width;
    final url = relayed ? src.fallbackUrl! : src.url;
    // A small CDN poster also serves as the hero's first frame. Reuse its
    // existing thumbnail key to avoid a second decode for the same pixels.
    final hero = big && (landscape || !isSmallPoster(url));
    final width = hero
        ? landscape
              ? (physical * .84).ceil().clamp(960, posters.lowRam ? 1280 : 1920)
              : (physical * (upgrade ? 1 : .46)).ceil().clamp(
                  640,
                  posters.lowRam ? 800 : 1080,
                )
        : landscape
        ? (physical * .30).ceil().clamp(384, 960)
        : (physical * .176).ceil().clamp(280, 520);
    final headers = Map<String, String>.from(src.headers)
      ..removeWhere(
        (k, v) =>
            !['User-Agent', 'Referer'].contains(k) ||
            v.contains(RegExp(r'[\r\n]')),
      );
    return PosterImage(
      CachedPoster(
        cleanUrl(url),
        headers,
        upgrade: upgrade,
        prefetch: prefetch,
      ),
      posters,
      width: width,
      height: landscape ? 1080 : width * 2,
      hero: hero,
      front: front && !hero,
    );
  }

  Widget art(
    Film f, {
    bool big = false,
    bool wide = false,
    bool front = false,
  }) {
    final pic = _posterFor(f);
    final enhanced = useArt(pic) ? artLookup.get(f) : null;
    final large =
        (big || (wide && (!hasHero || f.backdrop.isNotEmpty))) &&
            _artTarget?.$1 == f
        ? _largePoster
        : null;
    final landscapes = <String>{
      if (big || wide) ...[
        if (pic.isEmpty || !hd || large == f.backdrop) f.backdrop,
        enhanced?.wide ?? '',
      ],
    }..remove('');
    final choices = <String>{
      ...landscapes,
      if (large != null) large,
      enhanced?.poster ?? '',
      pic,
      f.item.pic,
    }.where((s) => s.trim().isNotEmpty).toList();
    Widget load(int index, [bool relayed = false]) {
      if (index >= choices.length) {
        return ColoredBox(
          color: const Color(0xff202024),
          child: big || wide || page == 0 || folders.isNotEmpty
              ? null
              : Center(
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: t(f.name, 15, lines: 3),
                  ),
                ),
        );
      }
      final landscape = landscapes.contains(choices[index]);
      final src = PosterSource.parse(choices[index]);
      Widget fallback() => !relayed && src.fallbackUrl != null
          ? load(index, true)
          : load(index + 1);
      try {
        final contained = wide && !landscape;
        final provider = posterImage(
          src,
          big: big,
          landscape: landscape,
          relayed: relayed,
          upgrade: choices[index] == large,
          front: front || (big && hasHero && col < 6),
        );
        return Image(
          // Keep a previous frame only for the same title, and retry on resume.
          key: ValueKey((CachedPoster.paused, f.id)),
          gaplessPlayback: big,
          image: provider,
          fit: contained ? BoxFit.contain : BoxFit.cover,
          alignment: big && !landscape
              ? const Alignment(0, -.47)
              : Alignment.center,
          filterQuality: FilterQuality.medium,
          frameBuilder: (context, child, frame, sync) {
            if (frame == null) {
              return provider.waiting(
                big && index + 1 == choices.length ? child : load(index + 1),
              );
            }
            if (!contained) return child;
            // Reuse the decoded poster for the soft edges of the focused card.
            return Stack(
              fit: StackFit.expand,
              children: [
                ImageFiltered(
                  imageFilter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
                  child: Transform.scale(scale: 3.3, child: child),
                ),
                const ColoredBox(color: Color(0x54000000)),
                child,
              ],
            );
          },
          // Image may keep the previous error until a replacement URL produces a frame.
          errorBuilder: (context, e, stack) => provider.waiting(fallback()),
        );
      } catch (_) {
        return fallback();
      }
    }

    return load(0);
  }

  Widget video() => FittedBox(
    fit: screen == Screen.player ? BoxFit.contain : BoxFit.cover,
    clipBehavior: Clip.hardEdge,
    child: SizedBox(
      width: 540 * aspect,
      height: 540,
      child: Texture(textureId: texture),
    ),
  );

  // The selected item borrows width from this row only. The height and
  // column count stay fixed, so a change of focus cannot move the next row.
  Widget posterRow(
    List<Film> films,
    int first,
    int selected, {
    required bool dimmed,
    int? shelf,
  }) {
    final grid = shelf == null;
    final expanded = selected >= first && selected < first + 6;
    final front = page == 1 && !grid;
    final gutter = front ? 33.0 : 52.0;
    final gap = front ? 16.0 : 12.0;
    final small = front ? 105.6 : 102.0;
    const wide = 286.0;
    const duration = Duration(milliseconds: 145);
    final children = <Widget>[];
    for (int i = first; i < math.min(first + 6, films.length); i++) {
      final f = films[i];
      final focus = i == selected;
      final width = !expanded
          ? (front ? 129.0 : 112.0)
          : focus
          ? wide
          : small;
      final left =
          gutter +
          (i - first) *
              (expanded
                  ? small + gap
                  : front
                  ? 153.0
                  : 147.0) +
          (expanded && i > selected ? wide - small : 0.0);
      final version = grid && focus && term.isNotEmpty && results.length > 1
          ? [
              f.name,
              f.item.year,
              f.item.siteName,
            ].whereType<String>().where((v) => v.isNotEmpty).join(' · ')
          : f.name;
      final poster = ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: Stack(
          fit: StackFit.expand,
          children: [
            RepaintBoundary(
              child: art(
                f,
                wide: focus,
                front:
                    i < 6 &&
                    (shelf ?? 0) == 0 &&
                    folders.isEmpty &&
                    (page != 0 || term.isEmpty),
              ),
            ),
            if (dimmed)
              ColoredBox(
                key: focus ? const ValueKey('poster-focus') : null,
                color: focus ? clear : const Color(0x48000000),
              ),
            if (focus && !grid) ...[
              fade(
                [clear, const Color(0xe6080809)],
                vertical: true,
                stops: [.48, 1],
              ),
              Positioned(
                left: 13,
                right: 13,
                bottom: 12,
                child: t(f.name, 19, weight: 7),
              ),
            ],
          ],
        ),
      );
      children.add(
        AnimatedPositioned(
          key: ValueKey(grid ? 'poster-$i' : 'poster-$shelf-$i-${f.id}'),
          duration: duration,
          curve: Curves.easeOutCubic,
          left: left,
          top: 0,
          width: width,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(height: posterHeight, child: poster),
              if (grid)
                Padding(
                  key: ValueKey('caption-$i'),
                  padding: const EdgeInsets.only(top: 10),
                  child: t(
                    version,
                    focus ? 17 : 14.5,
                    weight: focus ? 7 : 5,
                    color: focus ? Colors.white : dim,
                  ),
                ),
            ],
          ),
        ),
      );
    }
    return Stack(clipBehavior: Clip.none, children: children);
  }

  Widget scene(Film f, {bool previewArea = false}) {
    final motion = previewArea && texture >= 0 && rendered && cardFocus;
    return Stack(
      fit: StackFit.expand,
      children: [
        if (motion) video() else art(f, big: true),
        fade(
          [
            ink,
            const Color(0xeb080809),
            const Color(0x42080809),
            const Color(0x21080809),
          ],
          stops: [0, .20, .63, 1],
        ),
        fade(
          [const Color(0x95080809), clear, const Color(0x33080809), ink, ink],
          vertical: true,
          stops: [0, .28, .52, .91, 1],
        ),
        if (motion)
          Positioned(
            right: 50,
            bottom: 118,
            child: Container(
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.black38,
                border: Border.all(color: Colors.white60),
              ),
              child: const Icon(Icons.volume_off_outlined, size: 17),
            ),
          ),
      ],
    );
  }

  Widget title(Film f, double size) => Align(
    alignment: Alignment.centerLeft,
    child: FittedBox(
      fit: BoxFit.scaleDown,
      child: t(f.name, size, weight: 8, spacing: 1.2),
    ),
  );
  Widget featureCard(Film f) {
    final focused = !homeRows && cardFocus;
    final motion = focused && texture >= 0 && rendered;
    final activeSlide = homeRows ? lastFeature : col;
    final count = math.min(6, shelves.first.items.length);
    return Padding(
      padding: const EdgeInsets.fromLTRB(33, 0, 33, 12),
      child: AnimatedScale(
        scale: focused ? 1.025 : 1,
        alignment: Alignment.topCenter,
        duration: const Duration(milliseconds: 150),
        curve: Curves.easeOutCubic,
        child: ClipRRect(
          key: const ValueKey('home-feature'),
          borderRadius: BorderRadius.circular(13),
          child: Stack(
            fit: StackFit.expand,
            children: [
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 280),
                switchInCurve: Curves.easeOut,
                layoutBuilder: (child, previous) => Stack(
                  fit: StackFit.expand,
                  children: [
                    if (previous.isNotEmpty) previous.last,
                    if (child != null) child,
                  ],
                ),
                child: KeyedSubtree(
                  key: ValueKey((f.id, motion)),
                  child: motion ? video() : art(f, big: true),
                ),
              ),
              fade(
                [const Color(0xb4070709), const Color(0x1c070709), clear],
                stops: [0, .52, .84],
              ),
              fade(
                [clear, const Color(0x18050506), const Color(0xe2060607)],
                vertical: true,
                stops: [0, .52, 1],
              ),
              at(20, f.meta.isEmpty ? 295 : 267, title(f, 40), w: 600, h: 62),
              if (f.meta.isNotEmpty)
                at(22, 340, t(f.meta, 13.5, weight: 6), w: 660),
              if (count > 1)
                Positioned(
                  right: 22,
                  bottom: 24,
                  child: Row(
                    children: [
                      for (int i = 0; i < count; i++)
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 150),
                          margin: const EdgeInsets.only(left: 6),
                          width: i == activeSlide ? (focused ? 28 : 17) : 5,
                          height: 5,
                          decoration: BoxDecoration(
                            color: i == activeSlide
                                ? (focused ? red : Colors.white)
                                : Colors.white38,
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                    ],
                  ),
                ),
              if (motion)
                const Positioned(
                  top: 20,
                  right: 20,
                  child: Icon(Icons.volume_off_outlined, size: 19),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget homeScreen(List<Shelf> list, Film feature) => Stack(
    children: [
      Positioned.fill(
        child: AnimatedOpacity(
          opacity: homeRows ? 0 : 1,
          duration: const Duration(milliseconds: 190),
          child: const DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: Alignment(-.2, -1.18),
                radius: 1.35,
                colors: [Color(0xff642915), Color(0xff2d150e), ink],
                stops: [0, .58, 1],
              ),
            ),
          ),
        ),
      ),
      Positioned.fill(
        top: 72,
        child: _ShelfList(
          key: ValueKey((page, source)),
          headerHeight: 390,
          header: featureCard(feature),
          row: homeRows ? math.max(1, row) : 0,
          count: list.length,
          builder: (i) => shelfRow(i, list[i]),
        ),
      ),
      if (!homeRows)
        at(
          0,
          488,
          fade([clear, const Color(0x9e080809)], vertical: true),
          w: 960,
          h: 52,
        ),
    ],
  );

  Widget browse() {
    final f = current, list = shelves;
    if (f == null) {
      if (allShelvesHidden) return Center(child: actionPill('片单管理', !topFocus));
      return Center(
        child: t(
          page == 4
              ? '列表为空'
              : source?.catalogLoading == true || restoringOther
              ? '正在加载${nav[page]}…'
              : '当前片库暂无${nav[page]}',
          20,
          color: pale,
        ),
      );
    }
    if (page == 1)
      return homeScreen(
        list,
        homeRows ? list.first.items.elementAtOrNull(lastFeature) ?? f : f,
      );
    final lead = row == 0
        ? f
        : list.first.items.elementAtOrNull(shelfColumns[(page, 0)] ?? 0) ?? f;
    final brief = lead.desc.isEmpty;
    return Stack(
      children: [
        at(
          155,
          -22,
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 170),
            child: row == 0 ? scene(f, previewArea: true) : null,
          ),
          w: 805,
          h: 353,
        ),
        Positioned.fill(
          top: 72,
          child: _ShelfList(
            key: ValueKey((page, source)),
            header: Stack(
              children: [
                at(50, brief ? 32 : 7, title(lead, 42), w: 458, h: 55),
                at(
                  51,
                  brief ? 96 : 67,
                  t(lead.meta, 15.5, color: pale, weight: 6),
                  w: 442,
                ),
                if (!brief)
                  at(
                    51,
                    95,
                    t(lead.desc, 14.5, height: 1.4, lines: 2, color: pale),
                    w: 389,
                  ),
              ],
            ),
            row: row,
            count: list.length,
            builder: (i) => shelfRow(i, list[i]),
          ),
        ),
      ],
    );
  }

  Widget shelfRow(int index, Shelf shelf) {
    final films = shelf.items;
    final activeRow = index == row && !onFeature;
    final cursor = (activeRow ? col : shelfColumns[(page, index)] ?? 0)
        .clamp(0, math.max(0, films.length - 1))
        .toInt();
    final first = (cursor - 1).clamp(0, math.max(0, films.length - 6)).toInt();
    final selecting = cardFocus && !onFeature;
    final focused = activeRow && selecting;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        at(
          page == 1 ? 33 : 51,
          0,
          t(shelf.label, 18, weight: 7, color: activeRow ? Colors.white : pale),
          w: 690,
        ),
        if (activeRow)
          at(
            page == 1 ? 802 : 781,
            3,
            t(
              '${cursor + 1} / ${films.length}',
              14,
              align: TextAlign.right,
              color: pale,
            ),
            w: 125,
          ),
        Positioned.fill(
          top: 35,
          child: posterRow(
            films,
            first,
            focused ? cursor : -1,
            dimmed: selecting,
            shelf: index,
          ),
        ),
      ],
    );
  }

  Widget searchScreen() {
    if (pad != null) return padView(pad!);
    final all = cards, focus = !topFocus && query;
    final folder = folders.isNotEmpty;
    final selecting = cardFocus;
    final currentRow = query ? 0 : col ~/ 6;
    final header = Stack(
      children: [
        if (folder)
          at(
            52,
            9,
            t(folders.map((f) => f.card.name).join('  /  '), 19, weight: 7),
            w: 852,
          )
        else ...[
          at(
            237,
            8,
            Container(
              decoration: BoxDecoration(
                color: focus ? Colors.white : const Color(0xff26262a),
                borderRadius: BorderRadius.circular(26),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  Icon(
                    Icons.search,
                    size: 23,
                    color: focus ? ink : Colors.white,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: t(
                      term.isEmpty ? '搜索影片或剧集' : term,
                      17,
                      color: focus ? const Color(0xff353538) : Colors.white,
                      weight: 5,
                    ),
                  ),
                  if (busy) loader(),
                ],
              ),
            ),
            w: 486,
            h: 46,
          ),
          if (all.isNotEmpty) at(51, 69, t(shelves[0].label, 18, weight: 7)),
        ],
      ],
    );
    return Stack(
      children: [
        Positioned.fill(
          top: 72,
          child: _ShelfList(
            key: ValueKey((page, term, folders.lastOrNull)),
            header: header,
            headerHeight: folder ? 42 : 99,
            inset: 18,
            pitch: 217,
            row: currentRow,
            count: (all.length + 5) ~/ 6,
            builder: (r) =>
                posterRow(all, r * 6, selecting ? col : -1, dimmed: selecting),
          ),
        ),
        if (!folder && all.isEmpty && !busy && term.isNotEmpty)
          at(
            50,
            205,
            Center(
              child: t(warning.isNotEmpty ? warning : '暂无结果', 17, color: dim),
            ),
            w: 860,
          ),
        if (currentRow == 0 && all.length > 6)
          at(
            0,
            folder ? 361 : 418,
            fade([clear, ink], vertical: true, stops: [.03, .93]),
            w: 960,
            h: folder ? 179 : 122,
          ),
      ],
    );
  }

  Widget episodes() {
    final f = target!, begin = math.max(0, ep ~/ 4 - 2) * 4;
    final lines = detail?.sources ?? [];
    final activeColor = zone == 0 ? ink : Colors.white;
    final here = detail == null ? 0 : positions[progressKey(ep)] ?? 0;
    return Stack(
      children: [
        at(207, -20, scene(f), w: 753, h: 400),
        at(52, 43, title(f, 41), w: 510, h: 58),
        at(53, 112, t(f.meta, 16, color: pale, weight: 5), w: 562),
        if (busy)
          at(
            53,
            214,
            Row(
              children: [loader(), const SizedBox(width: 12), t('正在获取片源', 17)],
            ),
          )
        else if (detail == null)
          at(53, 218, t(warning, 17, lines: 3, height: 1.7), w: 555)
        else ...[
          at(
            52,
            157,
            Container(
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: zone == -1 ? Colors.white : const Color(0x78363639),
                borderRadius: BorderRadius.circular(30),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    saved.containsKey(f.id) || legacyIds.contains(f.id)
                        ? Icons.check
                        : Icons.add,
                    size: 21,
                    color: zone == -1 ? ink : Colors.white,
                  ),
                  const SizedBox(width: 7),
                  t(
                    '我的列表',
                    15.5,
                    weight: 6,
                    color: zone == -1 ? ink : Colors.white,
                  ),
                ],
              ),
            ),
            w: 138,
            h: 41,
          ),
          at(
            52,
            224,
            tile(
              zone == 0,
              Row(
                children: [
                  const SizedBox(width: 15),
                  t('片源', 15, color: zone == 0 ? ink : dim),
                  const SizedBox(width: 16),
                  Expanded(
                    child: t(
                      [
                        if (source != null &&
                            !lines[line].name.startsWith(
                              '${source!.lineOwner(lines[line]).name} · ',
                            ))
                          source!.lineOwner(lines[line]).name,
                        lines[line].name,
                      ].toSet().join('  ·  '),
                      16,
                      color: activeColor,
                      weight: 6,
                    ),
                  ),
                  if (lines.length > 1) ...[
                    Icon(Icons.chevron_left, size: 21, color: activeColor),
                    t('${line + 1} / ${lines.length}', 15, color: activeColor),
                    Icon(Icons.chevron_right, size: 21, color: activeColor),
                  ],
                  const SizedBox(width: 10),
                ],
              ),
              radius: 9,
            ),
            w: lines.length > 1 ? 410 : 331,
            h: 46,
          ),
          at(52, 295, t('选集', 19, weight: 7)),
          at(108, 299, t('共 $count 集', 15, color: dim)),
          if (here > 0)
            at(
              668,
              297,
              t(
                '继续播放    ${clockText(here)}',
                15,
                align: TextAlign.right,
                color: pale,
              ),
              w: 239,
            ),
          for (int i = begin; i < math.min(begin + 12, count); i++)
            at(
              52 + i % 4 * 217.0,
              332 + (i - begin) ~/ 4 * 60.0,
              tile(
                zone == 1 && ep == i,
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 9),
                  child: t(
                    lines[line].episodes[i].name,
                    16,
                    weight: 6,
                    color: ep == i && zone == 1 ? ink : Colors.white,
                  ),
                ),
                selected: ep == i,
              ),
              w: 205,
              h: 48,
            ),
        ],
      ],
    );
  }

  Widget playerSurface(List<Widget> overlay) {
    return ColoredBox(
      color: nativeVideo ? Colors.transparent : Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (texture >= 0) video(),
          if (warning.isNotEmpty)
            retry(warning)
          else if (!rendered && running)
            Center(child: loader())
          else if (!running)
            const Center(child: Icon(Icons.pause_circle_filled, size: 65)),
          if (warning.isEmpty && chrome)
            fade(
              [Colors.black87, clear, clear, Colors.black],
              vertical: true,
              stops: [0, .25, .62, 1],
            ),
          if (warning.isEmpty) ...overlay,
        ],
      ),
    );
  }

  Widget player() {
    final f = target!;
    final progress = duration > 0 ? (time / duration).clamp(0.0, 1.0) : 0.0;
    return playerSurface([
      if (chrome) ...[
        at(
          50,
          35,
          t(
            '${f.name}   ·   ${detail!.sources[line].episodes[liveEp].name}',
            20,
            weight: 6,
          ),
          w: 780,
        ),
        at(
          51,
          396,
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [t(clockText(time), 15), t(clockText(duration), 15)],
          ),
          w: 854,
        ),
        at(
          51,
          426,
          LinearProgressIndicator(
            value: progress,
            minHeight: controls == 0 ? 5 : 3,
            color: red,
            backgroundColor: Colors.white30,
          ),
          w: 854,
        ),
        if (controls == 0)
          at(
            45 + 854 * progress,
            422,
            const CircleAvatar(backgroundColor: Colors.white, radius: 6),
          ),
        at(
          47,
          450,
          Icon(running ? Icons.pause : Icons.play_arrow, size: 31),
          h: 44,
        ),
        for (int i = 1; i <= (liveEp + 1 < count ? 2 : 1); i++)
          at(
            793 - (i == 1 && liveEp + 1 < count ? 122 : 0),
            450,
            actionPill(i == 1 ? '选集' : '下一集', controls == i),
            w: 112,
            h: 44,
          ),
      ],
    ]);
  }

  Widget settingsScreen() {
    const labels = [
      '订阅地址',
      '静音预览',
      '自动播放下一集',
      '界面音效',
      '片单管理',
      '高级设置',
      '版本与开源许可',
      '高清海报 · TVmaze',
    ];
    return Stack(
      children: [
        at(64, 157, t('设置', 36, weight: 7)),
        for (int i = 0; i < (advanced ? 8 : 6); i++)
          at(
            370,
            (advanced ? 86 : 103) + i * (advanced ? 53.0 : 63.0),
            option(
              labels[i],
              [
                source?.name ?? (live.sources.isNotEmpty ? '直播' : '未设置'),
                '',
                '',
                '',
                '',
                advanced ? '收起' : '展开',
                '0.2',
                '',
              ][i],
              !topFocus && setting == i,
              i == 1
                  ? preview
                  : i == 2
                  ? auto
                  : i == 3
                  ? sound
                  : i == 7
                  ? hd
                  : null,
            ),
            w: 516,
            h: advanced ? 50 : 58,
          ),
      ],
    );
  }

  Widget option(
    String name,
    String value,
    bool focus, [
    bool? enabled,
  ]) => AnimatedScale(
    scale: focus ? 1.045 : 1,
    duration: const Duration(milliseconds: 155),
    curve: Curves.easeOutCubic,
    child: AnimatedContainer(
      duration: const Duration(milliseconds: 110),
      decoration: BoxDecoration(
        color: focus ? const Color(0xff303034) : clear,
        borderRadius: BorderRadius.circular(10),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 19),
      child: Row(
        children: [
          Expanded(
            child: t(name, 17, weight: 6, color: focus ? Colors.white : pale),
          ),
          if (enabled != null)
            Container(
              width: 43,
              height: 24,
              alignment: enabled ? Alignment.centerRight : Alignment.centerLeft,
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                color: enabled ? red : Colors.grey,
                borderRadius: BorderRadius.circular(14),
              ),
              child: const CircleAvatar(
                radius: 9,
                backgroundColor: Colors.white,
              ),
            )
          else ...[
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 183),
              child: t(value, 15, color: focus ? Colors.white : dim),
            ),
            const SizedBox(width: 8),
            Icon(
              Icons.chevron_right,
              color: focus ? Colors.white : dim,
              size: 21,
            ),
          ],
        ],
      ),
    ),
  );
  Widget sources() {
    if (phone != null) {
      return Stack(
        children: [
          at(62, 54, mark()),
          Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                t('扫码配置', 26, weight: 7),
                const SizedBox(height: 22),
                SizedBox.square(
                  dimension: 280,
                  child: phoneCode == null || busy
                      ? Center(child: loader())
                      : Image.memory(
                          phoneCode!,
                          fit: BoxFit.contain,
                          filterQuality: FilterQuality.none,
                          errorBuilder: (_, _, _) =>
                              Center(child: t('二维码生成失败', 17)),
                        ),
                ),
                const SizedBox(height: 16),
                t(warning, 15, color: const Color(0xffff9292)),
              ],
            ),
          ),
        ],
      );
    }
    final initial = library == null && address.isEmpty;
    final sites = library?.sources ?? const <Source>[];
    final count = sites.length + siteOffset;
    final index = siteRow;
    final first = math.max(0, math.min(index - 3, count - 7));
    Widget actions(bool focus) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        actionPill('输入订阅地址', focus && !phoneAction),
        const SizedBox(width: 14),
        actionPill('扫码配置', focus && phoneAction),
      ],
    );
    Widget entry(int i) {
      final focused = index == i;
      if (i == 0) return actions(focused);
      if (i == 1 && address.isNotEmpty) {
        final host = Uri.tryParse(address)?.host ?? '';
        return option(
          host.isEmpty ? '已保存的订阅' : host,
          warning.isEmpty ? '已保存' : '重试',
          focused,
        );
      }
      final site = sites[i - siteOffset];
      final status = site == source
          ? '使用中'
          : site.aggregate
          ? '聚合'
          : 'JSON';
      return option(site.name, status, focused);
    }

    final info = [if (library != null) '${library!.total} 个站点'].join(' · ');
    return Stack(
      children: [
        at(62, 54, mark()),
        if (initial)
          Center(child: busy ? loader() : actions(true))
        else ...[
          at(62, 150, t('订阅地址', 36, weight: 7)),
          at(63, 216, t(info, 16.5, color: dim, lines: 4), w: 243),
          for (int i = first; i < math.min(first + 7, count); i++)
            at(356, 63 + (i - first) * 57.0, entry(i), w: 544, h: 52),
          if (busy) at(64, 380, loader()),
        ],
        if (!busy && warning.isNotEmpty)
          at(
            initial ? 160 : 63,
            initial ? 322 : 349,
            t(
              warning,
              16,
              color: const Color(0xffff9292),
              align: initial ? TextAlign.center : TextAlign.left,
              lines: 4,
            ),
            w: initial ? 640 : 258,
          ),
      ],
    );
  }

  Widget about() => Padding(
    padding: const EdgeInsets.symmetric(vertical: 58, horizontal: 74),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        mark(),
        const SizedBox(height: 24),
        t('Android TV   0.2.0     ·     GPL v3', 19),
        const SizedBox(height: 12),
        t(
          '高清图库  TVmaze   ·   https://www.tvmaze.com   ·   CC BY-SA',
          15,
          color: pale,
        ),
        const SizedBox(height: 21),
        t('基于修狗 TV 1.5.1 开发。应用仅展示已添加订阅的内容。', 15, lines: 2, color: pale),
        const SizedBox(height: 21),
        t(
          '中文拼音字表    雾凇拼音  ·  GPL v3    github.com/iDvel/rime-ice',
          15,
          color: pale,
        ),
      ],
    ),
  );
}

// Keep one scroll position for the whole list. Incoming rows, posters and
// captions move together, including when the remote reverses mid-animation.
class _ShelfList extends StatefulWidget {
  final int row, count;
  final Widget Function(int) builder;
  final Widget? header;
  final double headerHeight, inset, pitch;
  const _ShelfList({
    super.key,
    required this.row,
    required this.count,
    required this.builder,
    this.header,
    this.headerHeight = 152,
    this.inset = 6,
    this.pitch = 231,
  });
  @override
  State<_ShelfList> createState() => _ShelfListState();
}

class _ShelfListState extends State<_ShelfList> {
  double get offset => widget.row == 0
      ? 0
      : widget.headerHeight + (widget.row - 1) * widget.pitch;
  late final controller = ScrollController(
    initialScrollOffset: offset,
    keepScrollOffset: false,
  );
  @override
  void didUpdateWidget(_ShelfList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.row != oldWidget.row) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !controller.hasClients) return;
        final target = offset.clamp(0.0, controller.position.maxScrollExtent);
        // A held key can overtake an unfinished transition.
        if ((target - controller.offset).abs() >
            math.max(widget.headerHeight, widget.pitch * 1.8)) {
          controller.jumpTo(target);
        } else {
          controller.animateTo(
            target,
            duration: const Duration(milliseconds: 170),
            curve: Curves.easeOutCubic,
          );
        }
      });
    }
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CustomScrollView(
    controller: controller,
    primary: false,
    physics: const NeverScrollableScrollPhysics(),
    scrollCacheExtent: const ScrollCacheExtent.pixels(32),
    slivers: [
      SliverToBoxAdapter(
        child: SizedBox(height: widget.headerHeight, child: widget.header),
      ),
      SliverPadding(
        padding: EdgeInsets.only(
          top: widget.inset,
          bottom: 468 - widget.inset - widget.pitch * math.min(2, widget.count),
        ),
        sliver: SliverFixedExtentList.builder(
          itemExtent: widget.pitch,
          itemCount: widget.count,
          itemBuilder: (_, index) => widget.builder(index),
        ),
      ),
    ],
  );
}
