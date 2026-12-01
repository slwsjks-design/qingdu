import 'package:flutter/material.dart';

import '../../core/theme/sakura_tokens.dart';
import '../../data/http_tts_engine.dart';
import '../../data/http_tts_store.dart';
import '../../data/prefs.dart';
import '../../platform/http_tts_client.dart';
import '../../platform/tts_service.dart';

/// 在线朗读引擎（HttpTTS）选择页。
///
/// 阅读 3.0 的在线朗读引擎本质是「一段 URL 模板 + 可选请求头」，
/// 合成结果是一段音频（mp3 / wav / 或 JSON 里的 base64）。
/// 这里列出内置且探活通过的引擎，选中后作为默认朗读引擎使用。
class HttpTtsSettingsPage extends StatefulWidget {
  const HttpTtsSettingsPage({super.key, required this.prefs});

  final AppPrefs prefs;

  @override
  State<HttpTtsSettingsPage> createState() => _HttpTtsSettingsPageState();
}

class _HttpTtsSettingsPageState extends State<HttpTtsSettingsPage> {
  String? _testingId;
  String? _testMessage;

  Future<void> _select(HttpTtsEngine engine) async {
    widget.prefs.setTtsEngine(engine.engineId);
    await TtsService.instance.setPreferredEngine(engine.engineId);
    if (!mounted) return;
    setState(() => _testMessage = '已选择「${engine.name}」');
  }

  Future<void> _test(HttpTtsEngine engine) async {
    setState(() {
      _testingId = engine.id;
      _testMessage = null;
    });
    try {
      final dirs = await _cacheDir();
      final result = await HttpTtsClient.instance.synthesize(
        engine: engine,
        text: '这是一段测试朗读文本。',
        speed: 10,
        outputDir: dirs,
        fileName: 'test_${engine.id}',
      );
      final ok = await TtsService.instance.playTestFile(result.path);
      if (!mounted) return;
      setState(() {
        _testMessage = ok ? '「${engine.name}」测试成功' : '「${engine.name}」能合成但播放失败';
      });
    } on HttpTtsTemplateException catch (e) {
      if (!mounted) return;
      setState(() => _testMessage = '「${engine.name}」需要登录信息：${e.message}');
    } on HttpTtsException catch (e) {
      if (!mounted) return;
      setState(() => _testMessage = '「${engine.name}」失败：${e.message}');
    } catch (e) {
      if (!mounted) return;
      setState(() => _testMessage = '「${engine.name}」失败：$e');
    } finally {
      if (mounted) setState(() => _testingId = null);
    }
  }

  Future<String> _cacheDir() async {
    final dir = await TtsService.instance.cacheSubDir('http_tts_test');
    return dir;
  }

  @override
  Widget build(BuildContext context) {
    final store = HttpTtsStore.shared;
    final sakura = context.sakura;
    return Scaffold(
      appBar: AppBar(title: const Text('在线朗读引擎')),
      body: store == null
          ? const Center(child: Text('还没有加载在线朗读引擎'))
          : AnimatedBuilder(
              animation: store,
              builder: (context, _) {
                final engines = store.engines;
                return ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                  children: [
                    Text(
                      '这些引擎直接用 HTTP 请求合成语音，不需要安装系统 TTS。'
                      '选一个能用的即可，建议先点「测试」。',
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.6,
                        color: sakura.inkSecondary,
                      ),
                    ),
                    if (_testMessage != null) ...[
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: sakura.surfaceSubtle,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          _testMessage!,
                          style: TextStyle(
                            fontSize: 12,
                            color: sakura.inkPrimary,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),
                    if (engines.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 40),
                        child: Center(
                          child: Text(
                            '没有可用的在线朗读引擎',
                            style: TextStyle(color: sakura.inkSecondary),
                          ),
                        ),
                      ),
                    for (final engine in engines)
                      _EngineTile(
                        engine: engine,
                        selected: widget.prefs.ttsEngine == engine.engineId,
                        testing: _testingId == engine.id,
                        onSelect: () => _select(engine),
                        onTest: _testingId == null ? () => _test(engine) : null,
                      ),
                  ],
                );
              },
            ),
    );
  }
}

class _EngineTile extends StatelessWidget {
  const _EngineTile({
    required this.engine,
    required this.selected,
    required this.testing,
    required this.onSelect,
    required this.onTest,
  });

  final HttpTtsEngine engine;
  final bool selected;
  final bool testing;
  final VoidCallback onSelect;
  final VoidCallback? onTest;

  @override
  Widget build(BuildContext context) {
    final sakura = context.sakura;
    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 8),
      color: sakura.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: selected
              ? Theme.of(context).colorScheme.primary
              : sakura.hairline,
        ),
      ),
      child: ListTile(
        leading: Icon(
          selected ? Icons.check_circle_rounded : Icons.circle_outlined,
          color: selected
              ? Theme.of(context).colorScheme.primary
              : sakura.inkSecondary,
        ),
        title: Text(
          engine.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 13.5),
        ),
        subtitle: Text(
          Uri.tryParse(engine.url.split(',').first.trim())?.host ?? '模板引擎',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 11, color: sakura.inkSecondary),
        ),
        trailing: testing
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : TextButton(
                onPressed: onTest,
                child: const Text('测试', style: TextStyle(fontSize: 12)),
              ),
        onTap: onSelect,
      ),
    );
  }
}
