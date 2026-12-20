import 'catalog.dart';
import 'pinyin.dart';

final _separators = RegExp(
  r'''[\s\u200B\uFEFF·•・:：.,，。!！?？…'"“”‘’《》〈〉「」『』()\[\]【】_\-–—]+''',
);
final _letters = RegExp(r'[a-z]+$');
final _roman = RegExp(r'^[a-z0-9]+$');
final _han = RegExp(r'[\u3400-\u9fff]');
String _fold(String text) => String.fromCharCodes(
  text.runes.map((c) => c >= 0xff01 && c <= 0xff5e ? c - 0xfee0 : c),
).toLowerCase().replaceAll('ü', 'v').replaceAll(_separators, '');

class _Title {
  final Film film;
  final String name, full, initials, keywords;
  _Title(this.film)
    : name = _fold(film.name),
      full = _fold(fullPinyin(film.name)),
      initials = _fold(pinyinInitials(film.name)),
      keywords = _fold(film.meta);

  int rank(String q, bool roman) {
    if (name == q) return 0;
    if (roman && (full == q || initials == q)) return 1;
    if (name.startsWith(q)) return 2;
    if (roman && (full.startsWith(q) || initials.startsWith(q))) return 3;
    if (name.contains(q)) return 4;
    if (roman && (full.contains(q) || initials.contains(q))) return 5;
    if (keywords.contains(q)) return 6;
    return -1;
  }
}

final _indexed = Expando<_Title>();

/// Built only when opening search, from this subscription's visible data.
/// Keep different editions available in results, but show a title only once
/// in the short suggestion list.
class TitleIndex {
  final _films = <String, _Title>{};
  void add(Film film) {
    if (film.item.isFolder ||
        film.item.action != null ||
        film.name.trim().isEmpty)
      return;
    _films.putIfAbsent(film.id, () => _indexed[film] ??= _Title(film));
  }

  List<Film> lookup(String text, {bool suggest = false, bool chinese = true}) {
    final q = _fold(text);
    if (q.isEmpty && !suggest) return [];
    final roman = chinese && _roman.hasMatch(q);
    final rows = List.generate(7, (_) => <_Title>[]);
    for (final title in _films.values) {
      final rank = q.isEmpty ? 0 : title.rank(q, roman);
      if (rank >= 0) rows[rank].add(title);
    }
    final seen = <String>{};
    final result = <Film>[];
    for (final row in rows) {
      for (final t in row) {
        if (suggest && !seen.add(t.name)) continue;
        result.add(t.film);
        if (suggest && result.length == 8) return result;
      }
    }
    return result;
  }

  // Never guess which of two distinct titles with the same initials was meant.
  String resolve(String input) {
    final q = _fold(input);
    if (!_roman.hasMatch(q) || q.length < 2 || !RegExp('[a-z]').hasMatch(q))
      return input.trim();
    _Title? only;
    for (final t in _films.values) {
      if (q == t.name) return input.trim();
      if ((q == t.full || q == t.initials) && _han.hasMatch(t.name)) {
        if (only != null && only.name != t.name) return input.trim();
        only = t;
      }
    }
    return only?.film.name ?? input.trim();
  }
}

class SearchPad {
  static const letters = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ1234567890';
  static const actions = ['删除', '清空', '中/英', '搜索'];
  static const pageSize = 7;
  static const field = -2, hanzi = -1;
  final index = TitleIndex();
  List<Film> suggestions = [];
  String text, candidates = '';
  bool chinese = true;
  int _start = 0;
  int x = 0, y = 0, pick = -1, candidate = 0;
  SearchPad(this.text) {
    edit(text);
  }
  Object get focus => (x, y, pick, candidate, chinese);
  int get first => (candidate ~/ pageSize) * pageSize;
  String get syllable =>
      _letters.firstMatch(text.substring(_start).toLowerCase())?.group(0) ?? '';
  bool get choosing => pick >= 0;
  int get columns => 4;
  void enterGrid() {
    if (suggestions.isNotEmpty)
      pick = y >= 3 && suggestions.length > columns ? columns : 0;
  }

  String query(String raw) => chinese ? index.resolve(raw) : raw.trim();

  void toggleLanguage() {
    chinese = !chinese;
    _start = text.length;
    edit(text);
  }

  void suggest() {
    final selected = choosing ? suggestions.elementAtOrNull(pick)?.name : null;
    suggestions = index.lookup(text, suggest: true, chinese: chinese);
    if (selected != null) {
      pick = suggestions.indexWhere((e) => e.name == selected);
    }
  }

  void edit(String value) {
    text = value;
    if (_start > value.length) _start = value.length;
    pick = -1;
    candidate = 0;
    candidates = !chinese || syllable.isEmpty ? '' : hanziCandidates(syllable);
    if (y < 0) y = 0;
    suggest();
  }

  void commitCharacter() {
    if (candidates.isEmpty) return;
    edit(
      text.substring(0, text.length - syllable.length) + candidates[candidate],
    );
  }

  void move(int dx, int dy) {
    if (choosing) {
      final stride = columns;
      final col = pick % stride;
      if (dx < 0) {
        pick = col == 0 ? -1 : pick - 1;
      } else if (dx > 0 && col + 1 < stride && pick + 1 < suggestions.length) {
        pick++;
      } else if (dy < 0 && pick >= stride) {
        pick -= stride;
      } else if (dy > 0 && pick < stride && suggestions.length > stride) {
        pick = (pick + stride).clamp(0, suggestions.length - 1);
      }
      return;
    }
    if (dy != 0) {
      var next = (y + dy).clamp(field, 6);
      if (next == hanzi && candidates.isEmpty) next = dy < 0 ? field : 0;
      if (next == 6 && y != 6) x = (x * 3 / 5).round();
      if (next != 6 && y == 6) x = (x * 5 / 3).round();
      y = next;
    } else if (y == field) {
      if (dx > 0) enterGrid();
    } else if (y == hanzi) {
      candidate = (candidate + dx).clamp(0, candidates.length - 1);
    } else {
      final end = y == 6 ? 3 : 5;
      if (x == end && dx > 0 && suggestions.isNotEmpty) {
        enterGrid();
      } else {
        x = (x + dx).clamp(0, end);
      }
    }
  }
}
