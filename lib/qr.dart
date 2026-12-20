import 'package:flutter/services.dart';

import 'catalog.dart' show Issue, Source, tv;

// Only explicit scan actions may cross this bridge. In particular, never treat
// a cookie import, sign-out or an arbitrary operation as an episode.
bool isScanAction(Object? value) =>
    value == 'LoginShow' ||
    value is String &&
        value.length <= 100 &&
        RegExp(
          r'^(?:[a-z0-9.-]+[_:-])*?(?:scan|qrcode|qrlogin|loginqr)(?:[_:-][a-z0-9.-]+)?$',
          caseSensitive: false,
        ).hasMatch(value.trim()) &&
        !RegExp(
          r'import|clear|delete|logout|cookie',
          caseSensitive: false,
        ).hasMatch(value);

/// Transient interaction, never added to a Film, history, logs or artwork cache.
class QrRequired extends Issue {
  final String kind;
  final String value;
  final Source? provider;
  final String flag;
  QrRequired([
    this.kind = 'picker',
    this.value = '',
    this.provider,
    this.flag = '',
  ]) : super('网盘需要登录');

  @override
  String toString() => text;
}

QrRequired? _code(Object? raw, {bool image = false}) {
  if (raw is Map) {
    return _code(raw['image'] ?? raw['img'], image: true) ??
        _code(raw['url'] ?? raw['content'] ?? raw['text']);
  }
  if (raw is! String) return null;
  final value = raw.trim();
  if (value.isEmpty || value.length > 320000) return null;
  if (RegExp(
        r'^data:image/(?:png|jpeg|webp);base64,',
        caseSensitive: false,
      ).hasMatch(value) ||
      value.startsWith('iVBORw0KGgo') ||
      value.startsWith('/9j/')) {
    return QrRequired('base64', value);
  }
  final uri = Uri.tryParse(value);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      RegExp(r'[\x00-\x20]').hasMatch(value) ||
      value.length > 2800) {
    return null;
  }
  final file = RegExp(r'\.(png|jpe?g|webp)$', caseSensitive: false);
  return QrRequired(image || file.hasMatch(uri.path) ? 'image' : 'link', value);
}

/// Called by source adapters before generic "no episodes/unsupported URL"
/// handling. Never opens a window itself: silent previews must stay silent.
void checkQrResponse(
  Map response, {
  Source? player,
  String arg = '',
  String flag = '',
}) {
  final rows = response['list'];
  final single = rows is List && rows.length == 1 ? rows.first : null;
  var needsLogin = false;
  for (final data in [response, response['data'], single]) {
    if (data is! Map) continue;
    final noContent =
        identical(data, single) &&
        (data['vod_play_url'] ?? '').toString().isEmpty &&
        (data['vod_tag'] ?? data['tag']) != 'folder' &&
        (data['action'] ?? data['vod_action']) == null &&
        RegExp(
          r'登录|授权|二维码|[cC]ookie',
        ).hasMatch('${data['vod_name']} ${data['vod_content']}');
    final msg = [
      data['msg'],
      data['errMsg'],
      data['message'],
      data['toast'],
      if (noContent) '${data['vod_name']} ${data['vod_content']}',
    ].whereType<String>().join(' ');
    if (RegExp(
      r'扫码|扫描二维码|请先?登[录陆]|未登[录陆]|登[录陆](?:已)?(?:过期|失效)|(?:网盘|云盘|夸克|阿里|百度|115|UC).{0,20}(?:授权|登[录陆]|cookie)|(?:cookie|登录态).{0,12}(?:失效|过期|配置|为空)',
      caseSensitive: false,
    ).hasMatch(msg)) {
      needsLogin = true;
    }
    for (final entry in data.entries) {
      final key = entry.key.toString().replaceAll('_', '').toLowerCase();
      if (!const {
        'qr',
        'qrcode',
        'qrcodeurl',
        'qrurl',
        'qrimage',
        'qrcodeimage',
        'qrimg',
        'qrcodebase64',
        'scanurl',
        'loginqr',
        'loginurl',
      }.contains(key))
        continue;
      final qr = _code(
        entry.value,
        image: key.endsWith('image') || key.endsWith('img'),
      );
      if (qr != null) throw qr;
    }
    if (needsLogin) {
      final web = _code(data['web']);
      if (web != null) throw web;
      // Some stations place a login image where an episode URL normally goes.
      // Never convert the actual video or a public share to a QR code.
      final image = _code(data['url'] ?? (noContent ? data['vod_pic'] : null));
      if (image != null && image.kind != 'link') throw image;
    }
  }
  if (!needsLogin) return;
  if (player != null && player.csp && arg.isNotEmpty) {
    // Only the foreground CSP process can attach its native login dialog.
    throw QrRequired('play', arg, player, flag);
  }
  throw QrRequired();
}

Map<String, String> _site(Source s) => {
  'site': s.api,
  'key': s.key,
  'ext': s.ext,
};

/// Only called for an explicit selection. No provider is silently logged into.
Future<String> runScanAction(Source source, String action) async {
  if (!source.csp || !isScanAction(action)) return '该站点不支持扫码';
  try {
    await tv.invokeMethod<bool>('qr', {
      ..._site(source),
      'kind': 'action',
      'action': action.trim(),
    });
    return '';
  } on PlatformException {
    return '无法打开扫码窗口';
  } on MissingPluginException {
    return '当前版本不支持扫码';
  }
}

/// Only the current subscription's configuration source may supply actions.
/// A result of true means "retry", never an assertion of login success.
Future<bool> showQr(
  QrRequired challenge, [
  Iterable<Source> sites = const [],
]) async {
  final drive = sites
      .where((s) => s.csp && s.api == 'csp_MyDriveGuard')
      .firstOrNull;
  if (challenge.kind == 'picker' && drive == null) return false;
  try {
    return await tv.invokeMethod<bool>('qr', {
          'kind': challenge.kind,
          if (challenge.value.isNotEmpty) 'value': challenge.value,
          if (challenge.provider case final provider?) ...{
            ..._site(provider),
            'action': challenge.flag,
            if (drive != null) ...{
              'driveKey': drive.key,
              'driveExt': drive.ext,
            },
          },
          if (challenge.kind == 'picker' && drive != null) ..._site(drive),
        }) ==
        true;
  } on PlatformException {
    return false;
  } on MissingPluginException {
    return false;
  }
}
