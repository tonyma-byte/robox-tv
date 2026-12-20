part of 'main.dart';

extension TvSearch on TvState {
  void openPad() {
    stop();
    task++;
    source?.cancelSearch();
    final editor = pad = SearchPad(term);
    final films = [
      ...items,
      ...results,
      ...saved.values,
      ...?source?.catalogItems,
    ];
    // Index only while editing. Break large subscriptions into short chunks
    // so remote control input can run between them.
    Future<void> index() async {
      final slice = Stopwatch()..start();
      for (int i = 0; i < films.length; i++) {
        editor.index.add(films[i]);
        if (i % 32 == 31 && slice.elapsedMicroseconds > 2200) {
          editor.suggest();
          refresh();
          await Future<void>.delayed(const Duration(milliseconds: 5));
          if (!mounted || pad != editor) return;
          slice.reset();
        }
      }
      editor.suggest();
      refresh();
    }

    unawaited(index());
  }

  void padKey(String key) {
    final editor = pad!;
    final (dx, dy) = direction(key);
    if (key == 'back') {
      if (editor.choosing) {
        editor.pick = -1;
      } else if (editor.y < 0) {
        editor.y = 0;
      } else {
        pad = null;
      }
    } else if (dx != 0 || dy != 0) {
      editor.move(dx, dy);
    } else if (key == 'ok' && editor.choosing) {
      submitSearch(editor.suggestions[editor.pick].name, literal: true);
      return;
    } else if (key == 'ok' && editor.y == SearchPad.field) {
      input(false);
      return;
    } else if (key == 'ok' && editor.y == SearchPad.hanzi) {
      editor.commitCharacter();
    } else {
      final value = switch (key) {
        'erase' => '删除',
        'search' => '搜索',
        'ok' when editor.y == 6 => SearchPad.actions[editor.x],
        'ok' => SearchPad.letters[editor.y * 6 + editor.x],
        _ => key.startsWith('type:') ? key.substring(5) : '',
      };
      switch (value) {
        case '中/英':
          editor.toggleLanguage();
        case '搜索':
          submitSearch(editor.text);
          return;
        case '清空':
          editor.edit('');
        case '删除':
          editor.edit(editor.text.characters.skipLast(1).toString());
        default:
          if (value.length == 1 &&
              SearchPad.letters.contains(value.toUpperCase()) &&
              editor.text.length < 80) {
            editor.edit(
              editor.text + (editor.chinese ? value.toUpperCase() : value),
            );
          }
      }
    }
    refresh();
  }

  Future<void> submitSearch(String raw, {bool literal = false}) async {
    final editor = pad!;
    final word = literal ? raw.trim() : editor.query(raw);
    final local = editor.index.lookup(word, chinese: editor.chinese);
    if (literal && local.length == 1) {
      choose(local.single);
      return;
    }
    pad = null;
    source?.cancelSearch();
    final i = ++task;
    warning = '';
    wanted = col = row = 0;
    term = word;
    results = local;
    query = results.isEmpty;
    final provider = source;
    final remote = provider != null && word.isNotEmpty;
    busy = remote && results.isEmpty;
    refresh();
    if (!remote) return;

    // Keep local titles navigable immediately. Replace exact source+ID
    // duplicates with the richer search result. Never merge by name alone.
    void publish(List<Film> batch) {
      if (!mounted || task != i || source != provider || word != term) return;
      final byId = {for (final f in batch) f.id: f};
      for (final f in local) {
        byId.putIfAbsent(f.id, () => f);
      }
      updateResults(byId.values.toList());
      busy = false;
      refresh();
    }

    try {
      final batch = await provider.find(word, onBatch: publish);
      publish(batch);
    } catch (_) {
      if (task != i || !mounted) return;
      busy = false;
      if (results.isEmpty) warning = '搜索源暂不可用';
      refresh();
    }
  }

  Widget padView(SearchPad p) {
    final han = p.candidates;
    final start = p.first;
    final last = math.min(start + SearchPad.pageSize, han.length);
    const width = 282.0;
    final onField = !p.choosing && p.y == SearchPad.field;
    const keyTop = 164.0, pitch = 46.0;
    Widget keycap(String label, bool focused, {bool candidate = false}) {
      final action = label.length > 1;
      final color = focused
          ? ink
          : action || candidate
          ? Colors.white
          : pale;
      final symbol = switch (label) {
        '删除' => Icons.backspace_outlined,
        '搜索' => Icons.search_rounded,
        _ => null,
      };
      final text = label == '中/英' ? (p.chinese ? '中文' : '英文') : label;
      return Center(
        child: Container(
          width: action
              ? 66
              : candidate
              ? 34
              : 39,
          height: candidate ? 34 : 39,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: focused
                ? Colors.white
                : action
                ? const Color(0xff222227)
                : clear,
            borderRadius: BorderRadius.circular(22),
          ),
          child: symbol == null
              ? t(
                  text,
                  action
                      ? 15
                      : candidate
                      ? 17
                      : 19,
                  weight: focused || action ? 7 : 5,
                  color: color,
                )
              : Icon(symbol, size: 21, color: color, semanticLabel: label),
        ),
      );
    }

    return Stack(
      children: [
        if (p.suggestions.length == 1 &&
            p.suggestions.first.backdrop.isNotEmpty)
          at(334, 0, scene(p.suggestions.first), w: 700, h: 554),
        at(
          34,
          78,
          Row(
            children: [
              Icon(
                onField ? Icons.keyboard_outlined : Icons.search_rounded,
                size: 24,
                color: onField ? Colors.white : dim,
              ),
              const SizedBox(width: 12),
              Flexible(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  reverse: true,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      t(p.text, 22, weight: 6),
                      if (!p.choosing)
                        Container(
                          margin: const EdgeInsets.only(left: 3),
                          width: 2,
                          height: 22,
                          color: red,
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          w: width,
          h: 44,
        ),
        at(
          34,
          121,
          ColoredBox(color: onField ? Colors.white : const Color(0xff424246)),
          w: width,
          h: onField ? 2 : 1,
        ),
        for (int i = start; i < last; i++)
          at(
            34 + (i - start) * (width / SearchPad.pageSize),
            126,
            keycap(
              han[i],
              !p.choosing && p.y == SearchPad.hanzi && p.candidate == i,
              candidate: true,
            ),
            w: width / SearchPad.pageSize,
            h: 34,
          ),
        for (int i = 0; i < SearchPad.letters.length; i++)
          at(
            34 + (i % 6) * 47.0,
            keyTop + (i ~/ 6) * pitch,
            keycap(
              SearchPad.letters[i],
              !p.choosing && p.y == i ~/ 6 && p.x == i % 6,
            ),
            w: 47,
            h: 41,
          ),
        for (int i = 0; i < SearchPad.actions.length; i++)
          at(
            34 + i * 72.0,
            464,
            keycap(SearchPad.actions[i], !p.choosing && p.y == 6 && p.x == i),
            w: 66,
            h: 39,
          ),
        for (final (i, f) in p.suggestions.indexed)
          at(
            358 + i % p.columns * 146,
            86 + i ~/ p.columns * 218,
            suggestion(f, p.pick == i, p.choosing),
            w: 130,
            h: 201,
          ),
      ],
    );
  }

  Widget suggestion(Film f, bool selected, bool choosing) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      AnimatedScale(
        duration: const Duration(milliseconds: 120),
        scale: selected ? 1.07 : 1,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(7),
          child: SizedBox(
            height: 172,
            child: Stack(
              fit: StackFit.expand,
              children: [
                art(f),
                if (choosing && !selected)
                  const ColoredBox(color: Color(0x66000000)),
              ],
            ),
          ),
        ),
      ),
      const Spacer(),
      t(
        f.name,
        15,
        weight: selected ? 7 : 5,
        color: selected ? Colors.white : pale,
      ),
    ],
  );
}
