part 'pinyin_data.dart';

/// Compact, tone-free search key. Latin letters and digits stay in place.
String fullPinyin(String text) => _convert(text, initials: false);

/// Retains each existing Latin letter or digit, and one letter per Hanzi.
String pinyinInitials(String text) => _convert(text, initials: true);

/// A single complete syllable returns a frequency-ordered, pageable string.
/// Every candidate fits in one UTF-16 code unit, including polyphonic entries.
String hanziCandidates(String syllable) {
  var key = syllable
      .trim()
      .toLowerCase()
      .replaceAll('u:', 'v')
      .replaceAll('ü', 'v');
  if (key == 'lue' || key == 'nue') {
    key = '${key[0]}ve';
  } else if (key.length >= 2 && 'jqxy'.contains(key[0]) && key[1] == 'v') {
    key = key.replaceRange(1, 2, 'u');
  }
  return _candidates[key] ?? '';
}

final _readings = <int, String>{
  for (final entry in _candidates.entries)
    for (final rune in entry.value.runes) rune: entry.key,
  for (final entry in _readingOverrides.entries)
    for (final rune in entry.value.runes) rune: entry.key,
};

// Exceptions for common words, titles and names. Match longer phrases first,
// for example 长相思 (chang) and 长相 (zhang).
const _phrases = <String, String>{
  '长相思': 'chang xiang si',
  '长相守': 'chang xiang shou',
  '长相': 'zhang xiang',
  '长大': 'zhang da',
  '长官': 'zhang guan',
  '长老': 'zhang lao',
  '长子': 'zhang zi',
  '长女': 'zhang nv',
  '长辈': 'zhang bei',
  '长孙': 'zhang sun',
  '长得': 'zhang de',
  '成长': 'cheng zhang',
  '生长': 'sheng zhang',
  '校长': 'xiao zhang',
  '家长': 'jia zhang',
  '船长': 'chuan zhang',
  '队长': 'dui zhang',
  '局长': 'ju zhang',
  '警长': 'jing zhang',
  '探长': 'tan zhang',
  '市长': 'shi zhang',
  '师长': 'shi zhang',
  '县长': 'xian zhang',
  '村长': 'cun zhang',
  '院长': 'yuan zhang',
  '团长': 'tuan zhang',
  '兄长': 'xiong zhang',
  '重庆': 'chong qing',
  '重复': 'chong fu',
  '重逢': 'chong feng',
  '重来': 'chong lai',
  '重返': 'chong fan',
  '重回': 'chong hui',
  '重生': 'chong sheng',
  '重启': 'chong qi',
  '重见': 'chong jian',
  '重聚': 'chong ju',
  '重组': 'chong zu',
  '重建': 'chong jian',
  '重现': 'chong xian',
  '重新': 'chong xin',
  '重温': 'chong wen',
  '重演': 'chong yan',
  '重叠': 'chong die',
  '重阳': 'chong yang',
  '重重': 'chong chong',
  '双重': 'shuang chong',
  '音乐': 'yin yue',
  '乐队': 'yue dui',
  '乐团': 'yue tuan',
  '乐曲': 'yue qu',
  '乐章': 'yue zhang',
  '乐器': 'yue qi',
  '乐谱': 'yue pu',
  '乐坛': 'yue tan',
  '乐师': 'yue shi',
  '乐手': 'yue shou',
  '爱乐': 'ai yue',
  '声乐': 'sheng yue',
  '配乐': 'pei yue',
  '交响乐': 'jiao xiang yue',
  '银行': 'yin hang',
  '行业': 'hang ye',
  '行家': 'hang jia',
  '行情': 'hang qing',
  '行列': 'hang lie',
  '排行': 'pai hang',
  '各行各业': 'ge hang ge ye',
  '哪吒': 'ne zha',
  '还珠': 'huan zhu',
  '还魂': 'huan hun',
  '还原': 'huan yuan',
  '归还': 'gui huan',
  '偿还': 'chang huan',
  '降魔': 'xiang mo',
  '降龙': 'xiang long',
  '投降': 'tou xiang',
  '降服': 'xiang fu',
  '甄嬛传': 'zhen huan zhuan',
  '水浒传': 'shui hu zhuan',
  '白蛇传': 'bai she zhuan',
  '英雄传': 'ying xiong zhuan',
  '楚乔传': 'chu qiao zhuan',
  '如懿传': 'ru yi zhuan',
  '芈月传': 'mi yue zhuan',
  '悟空传': 'wu kong zhuan',
  '外传': 'wai zhuan',
  '自传': 'zi zhuan',
  '传记': 'zhuan ji',
  '列传': 'lie zhuan',
  '正传': 'zheng zhuan',
  '调节': 'tiao jie',
  '调整': 'tiao zheng',
  '调皮': 'tiao pi',
  '弹琴': 'tan qin',
  '弹奏': 'tan zou',
  '弹指': 'tan zhi',
  '成都': 'cheng du',
  '首都': 'shou du',
  '都市': 'du shi',
  '京都': 'jing du',
  '帝都': 'di du',
  '西藏': 'xi zang',
  '宝藏': 'bao zang',
  '藏族': 'zang zu',
  '厦门': 'xia men',
  '朝夕': 'zhao xi',
  '朝花': 'zhao hua',
  '朝歌': 'zhao ge',
  '朝霞': 'zhao xia',
  '睡觉': 'shui jiao',
  '角色': 'jue se',
  '主角': 'zhu jue',
  '配角': 'pei jue',
  '角斗': 'jue dou',
  '角逐': 'jue zhu',
  '漂泊': 'piao bo',
  '沉没': 'chen mo',
  '淹没': 'yan mo',
  '没落': 'mo luo',
  '出没': 'chu mo',
  '曾志伟': 'zeng zhi wei',
  '曾国藩': 'zeng guo fan',
  '曾舜晞': 'zeng shun xi',
  '单于': 'chan yu',
  '单雄信': 'shan xiong xin',
  '单田芳': 'shan tian fang',
};

final _byHead = () {
  final indexed = <int, List<MapEntry<String, String>>>{};
  for (final entry in _phrases.entries) {
    (indexed[entry.key.codeUnitAt(0)] ??= []).add(entry);
  }
  for (final entries in indexed.values) {
    entries.sort((a, b) => b.key.length.compareTo(a.key.length));
  }
  return indexed;
}();

String _convert(String text, {required bool initials}) {
  final out = StringBuffer();
  final input = text.toLowerCase();
  var offset = 0;
  var consumed = 0;
  for (var rune in input.runes) {
    final start = offset;
    offset += rune > 0xffff ? 2 : 1;
    if (start < consumed) continue;

    // Accept full-width Latin letters and digits supplied by some IMEs.
    if (rune >= 0xff01 && rune <= 0xff5e) rune -= 0xfee0;
    if (rune == 0xfc) rune = 0x76; // ü → v
    if ((rune >= 97 && rune <= 122) || (rune >= 48 && rune <= 57)) {
      out.writeCharCode(rune);
      continue;
    }

    for (final entry in _byHead[rune] ?? const <MapEntry<String, String>>[]) {
      if (!input.startsWith(entry.key, start)) continue;
      for (final syllable in entry.value.split(' ')) {
        out.write(initials ? syllable[0] : syllable);
      }
      consumed = start + entry.key.length;
      break;
    }
    if (start < consumed) continue;
    final reading = _readings[rune];
    if (reading != null) out.write(initials ? reading[0] : reading);
  }
  return out.toString();
}
