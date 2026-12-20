import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// A single, short-lived upload page, bound only to the TV's LAN interface.
class PhoneSetup {
  HttpServer? _server;
  Timer? _expiry;
  bool _closed = false, _sending = false;

  Future<Uri> open(
    String ip,
    Future<bool> Function(String) submit,
    void Function() expired,
  ) async {
    final address = InternetAddress(ip);
    if (address.type != InternetAddressType.IPv4 ||
        address.address == '0.0.0.0' ||
        _closed) {
      throw const SocketException('LAN unavailable');
    }
    final random = Random.secure();
    final key = base64UrlEncode(List.generate(18, (_) => random.nextInt(256)));
    final server = await HttpServer.bind(address, 0);
    if (_closed) {
      await server.close(force: true);
      throw const SocketException('Closed');
    }
    _server = server;
    final url = Uri(scheme: 'http', host: ip, port: server.port, path: '/$key');
    server.idleTimeout = const Duration(seconds: 10);
    void expire() {
      if (_closed) return;
      close();
      expired();
    }

    server.listen((r) => _handle(r, url, submit), onError: (_) => expire());
    _expiry = Timer(const Duration(minutes: 5), expire);
    return url;
  }

  void close() {
    _closed = true;
    _expiry?.cancel();
    _server?.close(force: true);
    _server = null;
  }

  Future<void> _handle(
    HttpRequest r,
    Uri url,
    Future<bool> Function(String) submit,
  ) async {
    final res = r.response..persistentConnection = false;
    res.headers
      ..contentType = ContentType.html
      ..set('Cache-Control', 'no-store')
      ..set('Referrer-Policy', 'strict-origin')
      ..set(
        'Content-Security-Policy',
        "default-src 'none'; style-src 'unsafe-inline'; form-action 'self'; frame-ancestors 'none'; base-uri 'none'",
      );
    bool claimed = false, accepted = false;
    try {
      final origin = r.headers.value('origin');
      if (_closed ||
          r.uri.path != url.path ||
          r.uri.hasQuery ||
          r.headers.value('host') != url.authority ||
          (origin != null && origin != url.origin)) {
        res.statusCode = HttpStatus.notFound;
      } else if (r.method == 'GET' || r.method == 'HEAD') {
        res.write(_page());
      } else if (r.method != 'POST') {
        res.statusCode = HttpStatus.methodNotAllowed;
      } else if (r.headers.contentType?.mimeType !=
              'application/x-www-form-urlencoded' ||
          r.contentLength <= 0 ||
          r.contentLength > 16384) {
        res.statusCode = HttpStatus.badRequest;
        res.write(_page(error: true));
      } else {
        final body = await utf8.decoder
            .bind(r)
            .join()
            .timeout(const Duration(seconds: 8));
        final value = Uri.splitQueryString(body)['url']?.trim() ?? '';
        final uri = Uri.tryParse(value);
        if (_closed || _sending) {
          res.statusCode = HttpStatus.conflict;
          res.write(_page(message: '电视正在处理'));
        } else if (uri == null ||
            !{'http', 'https'}.contains(uri.scheme) ||
            uri.host.isEmpty ||
            uri.userInfo.isNotEmpty ||
            value.length > 4096 ||
            RegExp(r'[\x00-\x20\x7f]').hasMatch(value)) {
          res.statusCode = HttpStatus.badRequest;
          res.write(_page(error: true));
        } else {
          claimed = _sending = true;
          accepted = await submit(value);
          res.write(accepted ? _page(message: '已发送到电视') : _page(error: true));
        }
      }
    } catch (_) {
      if (!_closed) {
        res.statusCode = HttpStatus.badRequest;
        res.write(_page(error: true));
      }
    } finally {
      try {
        await res.close();
      } catch (_) {
        // The scanner may leave the page before the TV finishes validation.
      }
      if (accepted) close();
      if (claimed) _sending = false;
    }
  }
}

String _page({String? message, bool error = false}) =>
    '''<!doctype html>
<html lang="zh-CN"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>robox · 订阅地址</title><style>
*{box-sizing:border-box}body{background:#09090b;color:white;font:16px system-ui;margin:0;padding:13vh 24px}
main{max-width:420px;margin:auto}b{font:bold 34px Arial;letter-spacing:-2px;color:#fa1424}
h1{font-size:25px;margin:32px 0 18px}input,button{width:100%;font:inherit;color:white;border-radius:12px;border:none;padding:16px}
input{background:#202024;outline-color:#eee}button{background:#e50919;font-weight:600;margin-top:16px}p{color:#ff9494}
</style><main><b>robox</b><h1>${message ?? '订阅地址'}</h1>
${error ? '<p>请检查订阅地址</p>' : ''}
${message == null ? _form : ''}</main></html>''';

const _form = '''<form method="post" autocomplete="off">
<input name="url" inputmode="url" aria-label="订阅地址" placeholder="粘贴订阅地址"
 autocapitalize="none" spellcheck="false" maxlength="4096" required>
<button type="submit">发送到电视</button></form>''';
