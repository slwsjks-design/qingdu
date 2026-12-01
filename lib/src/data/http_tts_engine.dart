import 'dart:convert';

/// 阅读 3.0 的在线朗读引擎（HttpTTS）。
///
/// 只保留朗读真正用到的字段：URL 模板、请求头、contentType 与启用状态。
/// URL 支持 Legado 的「地址 + ,{json 选项}」写法，例如：
///
/// ```
/// http://tts.baidu.com/text2audio,{\n "method":"POST",
/// "body":"tex={{java.encodeURI(java.encodeURI(speakText))}}&spd={{(speakSpeed + 5) / 10 + 4}}"
/// }
/// ```
class HttpTtsEngine {
  const HttpTtsEngine({
    required this.id,
    required this.name,
    required this.url,
    this.contentType = '',
    this.header = '',
    this.enabled = true,
    this.order = 0,
  });

  final String id;
  final String name;
  final String url;
  final String contentType;
  final String header;
  final bool enabled;
  final int order;

  /// 存进 AppPrefs.ttsEngine 的值（与系统引擎包名区分开）。
  String get engineId => 'http:$id';

  static bool isHttpEngineId(String? value) =>
      value != null && value.startsWith('http:');

  static String idFromEngineId(String value) =>
      value.startsWith('http:') ? value.substring(5) : value;

  HttpTtsEngine copyWith({bool? enabled}) => HttpTtsEngine(
    id: id,
    name: name,
    url: url,
    contentType: contentType,
    header: header,
    enabled: enabled ?? this.enabled,
    order: order,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'url': url,
    'contentType': contentType,
    'header': header,
    'enabled': enabled,
    'order': order,
  };

  static HttpTtsEngine? fromJson(Map<String, dynamic> json) {
    final name = (json['name'] ?? '').toString().trim();
    final url = (json['url'] ?? '').toString().trim();
    if (name.isEmpty || url.isEmpty) return null;
    final rawId = (json['id'] ?? '').toString().trim();
    return HttpTtsEngine(
      id: rawId.isEmpty ? name.hashCode.toRadixString(16) : rawId,
      name: name,
      url: url,
      contentType: (json['contentType'] ?? '').toString().trim(),
      header: (json['header'] ?? '').toString().trim(),
      enabled: _asBool(json['enabled'] ?? json['isEnabled'], true),
      order: _asInt(json['order'] ?? json['sortOrder'], 0),
    );
  }

  static List<HttpTtsEngine> listFromJson(dynamic decoded) {
    final items = decoded is List ? decoded : <dynamic>[decoded];
    final out = <HttpTtsEngine>[];
    for (final item in items) {
      if (item is! Map) continue;
      final engine = fromJson(Map<String, dynamic>.from(item));
      if (engine != null) out.add(engine);
    }
    return out;
  }

  static bool _asBool(dynamic value, bool fallback) {
    if (value is bool) return value;
    if (value is num) return value != 0;
    if (value is String) {
      final v = value.trim().toLowerCase();
      if (v == 'true' || v == '1') return true;
      if (v == 'false' || v == '0') return false;
    }
    return fallback;
  }

  static int _asInt(dynamic value, int fallback) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value.trim()) ?? fallback;
    return fallback;
  }
}

/// 一次 HTTP TTS 请求的解析结果。
class HttpTtsRequest {
  const HttpTtsRequest({
    required this.uri,
    required this.method,
    required this.headers,
    required this.body,
    required this.charset,
  });

  final Uri uri;
  final String method;
  final Map<String, String> headers;
  final String? body;
  final String charset;
}

/// 模板求值失败（引擎需要登录信息、或表达式不受支持）。
class HttpTtsTemplateException implements Exception {
  const HttpTtsTemplateException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// HttpTTS 模板引擎：把 Legado 的 `{{...}}` 占位符展开成真实请求。
///
/// 支持：
/// - `{{speakText}}` / `{{key}}`
/// - `{{java.encodeURI(speakText)}}` 与双层编码
/// - `{{(speakSpeed + 5) / 10 + 4}}`、`{{String(...)}}` 这类算术表达式
/// - `{{java.encodeURI((speakSpeed + 5) / 10)}}`
///
/// 不支持的需要登录态的表达式会抛 [HttpTtsTemplateException]，由调用方
/// 提示「该引擎需要登录信息」。
class HttpTtsTemplate {
  HttpTtsTemplate._();

  static final RegExp _placeholder = RegExp(r'\{\{(.+?)\}\}');
  static final RegExp _paramSuffix = RegExp(r'\s*,\s*(?=\{)');

  /// 展开整个 URL 模板（含尾部 JSON 选项里的值）。
  static String expand(String template, String text, int speed) {
    return template.replaceAllMapped(_placeholder, (match) {
      final expr = (match.group(1) ?? '').trim();
      final value = _evalExpr(expr, text, speed);
      if (value == null) {
        throw HttpTtsTemplateException('不支持的模板表达式：$expr');
      }
      return value;
    });
  }

  /// 把「地址 + ,{json}」拆成结构化请求。
  static HttpTtsRequest buildRequest(
    HttpTtsEngine engine,
    String text,
    int speed,
  ) {
    final expanded = expand(engine.url, text, speed);
    final matcher = _paramSuffix.firstMatch(expanded);
    late final String rawUrl;
    Map<String, dynamic> options = const {};
    if (matcher != null) {
      rawUrl = expanded.substring(0, matcher.start).trim();
      final optionText = expanded.substring(matcher.end);
      try {
        final decoded = jsonDecode(optionText);
        if (decoded is Map) options = Map<String, dynamic>.from(decoded);
      } catch (_) {
        // 选项解析失败就按无选项处理，尽量让引擎还能用
      }
    } else {
      rawUrl = expanded.trim();
    }

    final headers = <String, String>{};
    final rawHeader = engine.header.trim();
    if (rawHeader.startsWith('{')) {
      try {
        final decoded = jsonDecode(rawHeader);
        if (decoded is Map) {
          decoded.forEach((key, value) {
            if (value != null) headers[key.toString()] = value.toString();
          });
        }
      } catch (_) {
        // 头部不是合法 JSON 时忽略
      }
    }
    final optionHeaders = options['headers'] ?? options['header'];
    if (optionHeaders is Map) {
      optionHeaders.forEach((key, value) {
        if (value != null) headers[key.toString()] = value.toString();
      });
    }

    final rawBody = options['body'];
    String? body;
    if (rawBody is String) {
      body = rawBody;
    } else if (rawBody is Map || rawBody is List) {
      body = jsonEncode(rawBody);
    }

    final method = (options['method'] ?? (body == null ? 'GET' : 'POST'))
        .toString()
        .toUpperCase();

    return HttpTtsRequest(
      uri: Uri.parse(rawUrl),
      method: method,
      headers: headers,
      body: body,
      charset: (options['charset'] ?? 'utf-8').toString(),
    );
  }

  /// 与 Java 的 `URLEncoder.encode(str, "UTF-8")` 保持一致：
  /// 空格编码成 `+`，只保留字母数字与 `.-*_`，其余按 UTF-8 字节编码成 `%XX`。
  ///
  /// 不用 `Uri.encodeComponent`：它把空格编成 `%20`、并把 `!~*'()` 当安全字符，
  /// 与阅读 3.0 的引擎模板语义不一致，会导致部分站点取不到正文。
  static String _javaUrlEncode(String input) {
    final buffer = StringBuffer();
    for (final byte in utf8.encode(input)) {
      if (byte == 0x20) {
        buffer.write('+');
      } else if ((byte >= 0x30 && byte <= 0x39) ||
          (byte >= 0x41 && byte <= 0x5A) ||
          (byte >= 0x61 && byte <= 0x7A) ||
          byte == 0x2E ||
          byte == 0x2D ||
          byte == 0x2A ||
          byte == 0x5F) {
        buffer.writeCharCode(byte);
      } else {
        buffer.write('%');
        buffer.write(byte.toRadixString(16).toUpperCase().padLeft(2, '0'));
      }
    }
    return buffer.toString();
  }

  // ---------- 表达式求值 ----------

  static String? _evalExpr(String expr, String text, int speed) {
    if (expr.isEmpty) return null;

    // java.encodeURI(...)：可嵌套，逐层 URL 编码
    if (expr.startsWith('java.encodeURI(') && expr.endsWith(')')) {
      final innerExpr = expr.substring(
        'java.encodeURI('.length,
        expr.length - 1,
      );
      final inner = _evalExpr(innerExpr.trim(), text, speed);
      if (inner == null) return null;
      return _javaUrlEncode(inner);
    }

    // String(...)：算术结果转字符串
    if (expr.startsWith('String(') && expr.endsWith(')')) {
      final innerExpr = expr.substring('String('.length, expr.length - 1);
      final inner = _evalExpr(innerExpr.trim(), text, speed);
      return inner;
    }

    if (expr == 'speakText' || expr == 'key') return text;

    // 需要登录信息 / 变量的表达式：明确标记不支持
    if (expr.contains('getLoginInfoMap') ||
        expr.contains('source.') ||
        expr.contains('java.get') ||
        expr.contains('cookie')) {
      throw const HttpTtsTemplateException('该引擎需要登录信息或额外变量');
    }

    final numeric = _Arithmetic(expr, speed).parse();
    if (numeric != null) {
      if (numeric == numeric.roundToDouble()) {
        return numeric.round().toString();
      }
      return numeric.toString();
    }
    return null;
  }
}

/// 极简算术求值器：支持 + - * / % 与括号、数字、speakSpeed。
class _Arithmetic {
  _Arithmetic(this.source, this.speed);

  final String source;
  final int speed;
  int _pos = 0;

  double? parse() {
    final value = _expr();
    if (value == null) return null;
    _skipSpaces();
    if (_pos != source.length) return null;
    return value;
  }

  double? _expr() {
    var left = _term();
    if (left == null) return null;
    while (true) {
      _skipSpaces();
      if (_pos >= source.length) return left;
      final op = source[_pos];
      if (op != '+' && op != '-') return left;
      _pos++;
      final right = _term();
      if (right == null) return null;
      left = op == '+' ? left! + right : left! - right;
    }
  }

  double? _term() {
    var left = _factor();
    if (left == null) return null;
    while (true) {
      _skipSpaces();
      if (_pos >= source.length) return left;
      final op = source[_pos];
      if (op != '*' && op != '/' && op != '%') return left;
      _pos++;
      final right = _factor();
      if (right == null) return null;
      if ((op == '/' || op == '%') && right == 0) return null;
      left = op == '*'
          ? left! * right
          : op == '/'
          ? left! / right
          : left! % right;
    }
  }

  double? _factor() {
    _skipSpaces();
    if (_pos >= source.length) return null;
    if (source[_pos] == '(') {
      _pos++;
      final value = _expr();
      _skipSpaces();
      if (_pos >= source.length || source[_pos] != ')') return null;
      _pos++;
      return value;
    }
    if (source.startsWith('speakSpeed', _pos)) {
      _pos += 'speakSpeed'.length;
      return speed.toDouble();
    }
    final start = _pos;
    while (_pos < source.length) {
      final c = source[_pos];
      if (c == '.' || (c.codeUnitAt(0) >= 48 && c.codeUnitAt(0) <= 57)) {
        _pos++;
      } else {
        break;
      }
    }
    if (start == _pos) return null;
    return double.tryParse(source.substring(start, _pos));
  }

  void _skipSpaces() {
    while (_pos < source.length && source[_pos] == ' ') {
      _pos++;
    }
  }
}
