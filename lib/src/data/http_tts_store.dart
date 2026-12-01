import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;

import '../platform/native_bridge.dart';
import 'http_tts_engine.dart';

/// 在线朗读引擎（HttpTTS）仓库：导入 / 导出 / 持久化。
///
/// 持久化位置：App files 目录下的 http_tts.json。
/// 结构：{"version": 1, "engines": [ {...} ]}
class HttpTtsStore extends ChangeNotifier {
  HttpTtsStore({this.dirsOverride});

  static HttpTtsStore? shared;

  final AppDirs? dirsOverride;

  final List<HttpTtsEngine> _engines = <HttpTtsEngine>[];
  AppDirs? _dirs;
  File? _file;
  Timer? _saveTimer;
  bool _loaded = false;

  List<HttpTtsEngine> get engines => List.unmodifiable(_engines);

  List<HttpTtsEngine> get enabled =>
      _engines.where((e) => e.enabled).toList(growable: false);

  bool get loaded => _loaded;

  HttpTtsEngine? byId(String id) {
    for (final e in _engines) {
      if (e.id == id) return e;
    }
    return null;
  }

  HttpTtsEngine? byEngineId(String engineId) {
    if (!HttpTtsEngine.isHttpEngineId(engineId)) return null;
    return byId(HttpTtsEngine.idFromEngineId(engineId));
  }

  Future<void> load() async {
    _dirs = dirsOverride ?? await NativeBridge.appDirs();
    _file = File('${_dirs!.files}/http_tts.json');
    try {
      if (await _file!.exists()) {
        final decoded = jsonDecode(await _file!.readAsString());
        if (decoded is Map && decoded['engines'] is List) {
          _engines
            ..clear()
            ..addAll(HttpTtsEngine.listFromJson(decoded['engines']));
        }
      }
    } catch (_) {
      // 读取失败按空处理
    }
    _loaded = true;
    notifyListeners();
  }

  /// 首次启动从内置资产导入引擎清单（已导入过则跳过）。
  Future<int> ensureBuiltinEngines() async {
    if (_engines.isNotEmpty) return 0;
    try {
      final raw = await rootBundle.loadString(
        'assets/sources/builtin_http_tts.json',
      );
      return await importFromText(raw);
    } catch (_) {
      return 0;
    }
  }

  /// 从 JSON 文本导入（数组或 {"engines":[...]}）。
  Future<int> importFromText(String raw) async {
    final trimmed = raw.trim().replaceFirst('\uFEFF', '');
    if (trimmed.isEmpty) return 0;
    dynamic decoded;
    try {
      decoded = jsonDecode(trimmed);
    } catch (_) {
      return 0;
    }
    final list = decoded is List
        ? decoded
        : (decoded is Map && decoded['engines'] is List
              ? decoded['engines']
              : <dynamic>[]);
    final parsed = HttpTtsEngine.listFromJson(list);
    if (parsed.isEmpty) return 0;
    final indexById = <String, int>{
      for (var i = 0; i < _engines.length; i++) _engines[i].id: i,
    };
    var added = 0;
    for (final engine in parsed) {
      final existing = indexById[engine.id];
      if (existing == null) {
        _engines.add(engine);
        indexById[engine.id] = _engines.length - 1;
        added++;
      } else {
        // 保留用户改过的启用状态
        _engines[existing] = engine.copyWith(
          enabled: _engines[existing].enabled,
        );
      }
    }
    _engines.sort((a, b) {
      final byOrder = a.order.compareTo(b.order);
      return byOrder != 0 ? byOrder : a.name.compareTo(b.name);
    });
    if (added > 0) {
      _saveSoon();
      notifyListeners();
    }
    return added;
  }

  String exportJson() => const JsonEncoder.withIndent('  ').convert({
    'version': 1,
    'engines': _engines.map((e) => e.toJson()).toList(),
  });

  Future<void> setEnabled(String id, bool enabled) async {
    final index = _engines.indexWhere((e) => e.id == id);
    if (index < 0) return;
    if (_engines[index].enabled == enabled) return;
    _engines[index] = _engines[index].copyWith(enabled: enabled);
    _saveSoon();
    notifyListeners();
  }

  Future<void> remove(String id) async {
    final before = _engines.length;
    _engines.removeWhere((e) => e.id == id);
    if (_engines.length != before) {
      _saveSoon();
      notifyListeners();
    }
  }

  void _saveSoon() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 300), _save);
  }

  Future<void> flush() {
    _saveTimer?.cancel();
    return _save();
  }

  Future<void> _save() async {
    final file = _file;
    if (file == null) return;
    try {
      await file.writeAsString(exportJson(), flush: true);
    } catch (_) {
      // 写盘失败不影响本次使用
    }
  }
}
