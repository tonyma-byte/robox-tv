import 'package:flutter_test/flutter_test.dart';
import 'package:robox_tv/pinyin.dart';

void main() {
  test(
    'uses title context, including a longer phrase with the same prefix',
    () {
      const examples = <String, (String, String)>{
        '重庆森林': ('chongqingsenlin', 'cqsl'),
        '重案': ('zhongan', 'za'),
        '长安十二时辰': ('changanshiershichen', 'casesc'),
        '长相思': ('changxiangsi', 'cxs'),
        '长相': ('zhangxiang', 'zx'),
        '长大': ('zhangda', 'zd'),
        '快乐音乐会': ('kuaileyinyuehui', 'klyyh'),
        '行星与银行': ('xingxingyuyinhang', 'xxyyh'),
        '哪吒之魔童降世': ('nezhazhimotongjiangshi', 'nzzmtjs'),
        '甄嬛传': ('zhenhuanzhuan', 'zhz'),
        '流浪地球': ('liulangdiqiu', 'lldq'),
        '庆余年 第二季': ('qingyuniandierji', 'qyndej'),
      };
      for (final entry in examples.entries) {
        expect(fullPinyin(entry.key), entry.value.$1, reason: entry.key);
        expect(pinyinInitials(entry.key), entry.value.$2, reason: entry.key);
      }
    },
  );

  test('keeps alphanumerics and ignores punctuation around titles', () {
    expect(fullPinyin('TV 4K-第2季'), 'tv4kdi2ji');
    expect(pinyinInitials('TV 4K-第2季'), 'tv4kd2j');
    expect(fullPinyin('👀《长相思》２ ＴＶ'), 'changxiangsi2tv');
    expect(pinyinInitials('👀《长相思》２ ＴＶ'), 'cxs2tv');
    expect(fullPinyin('𰻝面'), 'biangmian');
    expect(fullPinyin('  '), isEmpty);
    expect(pinyinInitials(''), isEmpty);
  });

  test('returns frequency-ordered, unique candidates that can be paged', () {
    final chars = hanziCandidates('  SHI ');
    expect(chars, startsWith('是时事'));
    expect(chars.length, greaterThan(20));
    expect(chars.runes.length, chars.length);
    expect(chars.runes.toSet(), hasLength(chars.length));
    expect(hanziCandidates('zhong'), startsWith('中'));
    expect(hanziCandidates('zhong'), contains('重'));
    expect(hanziCandidates('chong'), contains('重'));
    expect(hanziCandidates('zhang'), contains('长'));
    expect(hanziCandidates('chang'), contains('长'));
  });

  test('accepts v, ü and u: and standard j/q/x/y spellings', () {
    expect(fullPinyin('绿女'), 'lvnv');
    expect(hanziCandidates('LÜ'), startsWith('绿'));
    expect(hanziCandidates('lv'), hanziCandidates('lü'));
    expect(hanziCandidates('NU:'), startsWith('女'));
    expect(hanziCandidates('nue'), hanziCandidates('nve'));
    expect(hanziCandidates('jv'), hanziCandidates('ju'));
    expect(hanziCandidates('xüe'), contains('学'));
  });

  test('does not turn partial, invalid or multiple syllables into Hanzi', () {
    for (final input in ['', 'z', 'zh', 'cq', 'abc', 'chongqing', 'chang an']) {
      expect(hanziCandidates(input), isEmpty, reason: input);
    }
  });
}
