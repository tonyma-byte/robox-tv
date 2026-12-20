import 'dart:convert';
import 'package:flutter/foundation.dart';

/// 站源海报地址的解析结果。
///
/// 站源（FongMi / CatVod 体系）习惯把取图要带的请求头拼在地址尾巴上：
/// `https://host/a.jpg@Referer=https://x/@User-Agent=Mozilla/5.0 (...)`，
/// 也有 `@Headers={"Referer":"..."}`、`@Cookie=...`。手机端 `ImgUtil.getUrl` 会拆开，
/// 桌面端此前把整串原样交给 `NetworkImage`——地址非法或服务端 404，海报全空。
@immutable
class PosterSource {
  const PosterSource(this.url, {this.headers = const {}, this.fallbackUrl});

  /// 去掉 `@头=值` 尾巴后的真实地址
  final String url;

  /// 尾巴里声明的请求头（键已规范化，值已去首尾空白）
  final Map<String, String> headers;

  /// 主地址失败时再试的地址：站源中转（`…/db.php?url=<原图>`）挂掉时直取原图
  final String? fallbackUrl;

  /// 与 FongMi `ImgUtil.getUrl` 同口径：任一 `@Headers=` / `@Cookie=` / `@Referer=` /
  /// `@User-Agent=` 存在时，地址取第一个 `@` 之前；各值取到下一个 `@` 为止。
  static PosterSource parse(String pic) {
    final raw = pic.trim();
    final headers = <String, String>{};
    var hasParam = false;

    String? valueOf(String marker) {
      final at = raw.indexOf(marker);
      if (at < 0) return null;
      hasParam = true;
      final rest = raw.substring(at + marker.length);
      final end = rest.indexOf('@');
      return (end < 0 ? rest : rest.substring(0, end)).trim();
    }

    final json = valueOf('@Headers=');
    if (json != null && json.isNotEmpty) {
      try {
        final decoded = jsonDecode(json);
        if (decoded is Map) {
          decoded.forEach((k, v) {
            if (k != null && v != null) {
              headers[_fixHeader(k.toString())] = v.toString().trim();
            }
          });
        }
      } catch (_) {
        // 非法 JSON：与手机端一样忽略这一段
      }
    }
    final cookie = valueOf('@Cookie=');
    if (cookie != null && cookie.isNotEmpty) headers['Cookie'] = cookie;
    final referer = valueOf('@Referer=');
    if (referer != null && referer.isNotEmpty) headers['Referer'] = referer;
    final ua = valueOf('@User-Agent=');
    if (ua != null && ua.isNotEmpty) headers['User-Agent'] = ua;

    final url = hasParam ? raw.substring(0, raw.indexOf('@')).trim() : raw;
    return PosterSource(url,
        headers: Map.unmodifiable(headers), fallbackUrl: _relayTarget(url));
  }

  /// `ua` / 任意大小写的 user-agent 统一成 `User-Agent`（对齐 FongMi `UrlUtil.fixHeader`）。
  static String _fixHeader(String key) {
    final k = key.trim();
    if (k.toLowerCase() == 'ua' || k.toLowerCase() == 'user-agent') {
      return 'User-Agent';
    }
    if (k.toLowerCase() == 'referer') return 'Referer';
    if (k.toLowerCase() == 'cookie') return 'Cookie';
    return k;
  }

  /// 站源图片中转：查询参数 `url` 本身是 http(s) 图片地址时，把它当回落。
  static String? _relayTarget(String url) {
    final q = url.indexOf('?');
    if (q < 0) return null;
    for (final part in url.substring(q + 1).split('&')) {
      if (!part.startsWith('url=')) continue;
      var value = part.substring(4);
      try {
        value = Uri.decodeComponent(value);
      } catch (_) {
        // 原样使用
      }
      return value.startsWith('http://') || value.startsWith('https://')
          ? value
          : null;
    }
    return null;
  }

  bool get needsCustomFetch => headers.isNotEmpty || fallbackUrl != null;
}
