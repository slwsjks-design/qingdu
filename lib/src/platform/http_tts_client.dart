import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../data/http_tts_engine.dart';

/// 内部信号：服务器限流（429）。
class _RateLimited implements Exception {
  const _RateLimited();
}

/// 一次 HttpTTS 合成失败。
class HttpTtsException implements Exception {
  const HttpTtsException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// HttpTTS 合成结果：落地后的音频文件路径。
class HttpTtsResult {
  const HttpTtsResult(this.path, this.mimeType);

  final String path;
  final String mimeType;
}

/// 在线朗读引擎客户端：按引擎模板发请求 → 解析响应 → 落地成可播放文件。
///
/// 原生侧只认本地文件（`ttsPlayFile`），所以这里统一把音频写到缓存目录，
/// 再把路径交给 TtsService 播放，避免改动原生实现。
class HttpTtsClient {
  HttpTtsClient._();

  static final HttpTtsClient instance = HttpTtsClient._();

  static const Duration _timeout = Duration(seconds: 20);

  /// 合成一段文本并返回本地音频文件。
  Future<HttpTtsResult> synthesize({
    required HttpTtsEngine engine,
    required String text,
    required int speed,
    required String outputDir,
    required String fileName,
  }) async {
    final request = HttpTtsTemplate.buildRequest(engine, text, speed);
    final bytes = await _fetch(request);
    if (bytes.isEmpty) {
      throw const HttpTtsException('引擎没有返回音频数据');
    }
    final (mimeType, ext) = _detectAudio(bytes, request);
    final dir = Directory(outputDir);
    if (!dir.existsSync()) dir.createSync(recursive: true);
    final file = File('$outputDir/$fileName.$ext');
    await file.writeAsBytes(bytes, flush: true);
    return HttpTtsResult(file.path, mimeType);
  }

  /// 默认请求头：不少在线 TTS 会拦截非浏览器 UA，这里给一个通用移动端 UA。
  /// 引擎自带 header 里的同名键优先级更高，会覆盖这里的默认值。
  static const Map<String, String> _defaultHeaders = {
    'User-Agent':
        'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 '
        '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36',
    'Accept': 'audio/*,*/*',
    'Accept-Language': 'zh-CN,zh;q=0.9',
  };

  Future<Uint8List> _fetch(HttpTtsRequest request) async {
    // 429 = 引擎限流（同一 IP 短时间请求过多）。等一会儿重试一次，
    // 仍失败再把「限流」这件事明确告诉用户，方便换个引擎。
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        return await _fetchOnce(request);
      } on _RateLimited {
        if (attempt == 1) {
          throw const HttpTtsException('引擎限流（HTTP 429），请稍后再试或换一个引擎');
        }
        await Future<void>.delayed(const Duration(seconds: 2));
      }
    }
    throw const HttpTtsException('引擎限流（HTTP 429）');
  }

  Future<Uint8List> _fetchOnce(HttpTtsRequest request) async {
    final client = http.Client();
    try {
      final message = http.Request(request.method, request.uri);
      message.headers.addAll(_defaultHeaders);
      message.headers.addAll(request.headers);
      if (request.body != null) {
        final encoding = request.charset.toLowerCase() == 'gbk'
            ? _gbkFallback(request.body!)
            : utf8.encode(request.body!);
        message.bodyBytes = Uint8List.fromList(encoding);
        if (!message.headers.keys.any(
          (k) => k.toLowerCase() == 'content-type',
        )) {
          message.headers['Content-Type'] = 'application/x-www-form-urlencoded';
        }
      }
      final streamed = await client.send(message).timeout(_timeout);
      final response = await http.Response.fromStream(streamed);
      if (response.statusCode == 429) {
        throw const _RateLimited();
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpTtsException('HTTP ${response.statusCode}');
      }
      return _resolveAudioBytes(
        response.bodyBytes,
        response.headers['content-type'] ?? '',
      );
    } on _RateLimited {
      rethrow;
    } on HttpTtsException {
      rethrow;
    } on TimeoutException {
      throw const HttpTtsException('请求超时');
    } catch (e) {
      throw HttpTtsException('请求失败：$e');
    } finally {
      client.close();
    }
  }

  /// 判断响应是不是音频；不是的话尝试 `data:` URI 与 JSON 里的 base64 字段。
  Uint8List _resolveAudioBytes(Uint8List raw, String contentType) {
    if (contentType.toLowerCase().startsWith('audio/') && raw.isNotEmpty) {
      return raw;
    }
    if (_looksLikeAudio(raw)) return raw;

    final text = utf8.decode(raw, allowMalformed: true).trim();
    if (text.isEmpty) return raw;

    // data:audio/mp3;base64,xxxx
    if (text.startsWith('data:')) {
      final comma = text.indexOf(',');
      if (comma > 0) {
        final header = text.substring(0, comma).toLowerCase();
        final payload = text.substring(comma + 1).trim();
        if (header.contains(';base64')) {
          try {
            return base64Decode(payload);
          } catch (_) {
            // 落到下面继续尝试
          }
        }
      }
    }

    // 有些引擎把音频塞在 JSON 里（火山 / 微软这类）
    try {
      final decoded = jsonDecode(text);
      final base64Text = _findBase64Audio(decoded);
      if (base64Text != null && base64Text.isNotEmpty) {
        return base64Decode(base64Text);
      }
    } catch (_) {
      // 不是 JSON
    }

    // 返回了 HTML 错误页 / 纯文本：把前 120 字带出来方便排查
    final hint = text.length > 120 ? text.substring(0, 120) : text;
    throw HttpTtsException('引擎返回的不是音频：$hint');
  }

  String? _findBase64Audio(dynamic node) {
    if (node is String) {
      if (node.startsWith('data:') && node.contains(';base64,')) {
        return node.substring(node.indexOf(',') + 1);
      }
      return null;
    }
    if (node is Map) {
      for (final key in const [
        'data',
        'audio',
        'audioContent',
        'audio_content',
        'result',
        'content',
        'base64',
      ]) {
        final value = node[key];
        if (value is String && value.length > 64) return value;
        if (value is Map) {
          final nested = _findBase64Audio(value);
          if (nested != null) return nested;
        }
      }
      for (final value in node.values) {
        final nested = _findBase64Audio(value);
        if (nested != null) return nested;
      }
    }
    if (node is List) {
      for (final value in node) {
        final nested = _findBase64Audio(value);
        if (nested != null) return nested;
      }
    }
    return null;
  }

  bool _looksLikeAudio(Uint8List bytes) {
    if (bytes.length < 4) return false;
    // ID3 (mp3)
    if (bytes[0] == 0x49 && bytes[1] == 0x44 && bytes[2] == 0x33) return true;
    // RIFF (wav)
    if (bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46) {
      return true;
    }
    // OggS
    if (bytes[0] == 0x4F &&
        bytes[1] == 0x67 &&
        bytes[2] == 0x67 &&
        bytes[3] == 0x53) {
      return true;
    }
    // fLaC
    if (bytes[0] == 0x66 &&
        bytes[1] == 0x4C &&
        bytes[2] == 0x61 &&
        bytes[3] == 0x43) {
      return true;
    }
    // ftyp (m4a/mp4)
    if (bytes.length > 8 &&
        bytes[4] == 0x66 &&
        bytes[5] == 0x74 &&
        bytes[6] == 0x79 &&
        bytes[7] == 0x70) {
      return true;
    }
    // mp3 帧同步 0xFF 0xEx
    if (bytes[0] == 0xFF && (bytes[1] & 0xE0) == 0xE0) return true;
    return false;
  }

  (String, String) _detectAudio(Uint8List bytes, HttpTtsRequest request) {
    if (bytes.length >= 4) {
      if (bytes[0] == 0x52 && bytes[1] == 0x49 && bytes[2] == 0x46) {
        return ('audio/wav', 'wav');
      }
      if (bytes[0] == 0x4F && bytes[1] == 0x67 && bytes[2] == 0x67) {
        return ('audio/ogg', 'ogg');
      }
      if (bytes[0] == 0x66 && bytes[1] == 0x4C && bytes[2] == 0x61) {
        return ('audio/flac', 'flac');
      }
      if (bytes.length > 8 &&
          bytes[4] == 0x66 &&
          bytes[5] == 0x74 &&
          bytes[6] == 0x79 &&
          bytes[7] == 0x70) {
        return ('audio/mp4', 'm4a');
      }
    }
    final hint = (request.body ?? request.uri.toString()).toLowerCase();
    if (hint.contains('wav')) return ('audio/wav', 'wav');
    if (hint.contains('ogg')) return ('audio/ogg', 'ogg');
    return ('audio/mpeg', 'mp3');
  }

  /// 极简 GBK 兼容：只用于 charset 声明为 gbk 的引擎。
  /// Dart 标准库没有 GBK 编码表，这里退回 UTF-8，至少不会抛异常。
  List<int> _gbkFallback(String text) => utf8.encode(text);
}
