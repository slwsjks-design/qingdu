// 在线搜索：一次输入，多源并发搜索；同书多源自动合并展示，详情页可切换来源。
import 'dart:async';

import 'package:flutter/material.dart';

import '../../data/book_store.dart';
import '../../data/prefs.dart';
import '../../features/book_source/source_debugger_page.dart';
import '../../source/models.dart';
import '../../source/online_repo.dart';
import '../../source/source_store.dart';
import 'online_book_page.dart';

class SourceSearchPage extends StatefulWidget {
  const SourceSearchPage({
    super.key,
    required this.store,
    required this.bookStore,
    required this.prefs,
    this.initialQuery,
  });

  final SourceStore store;
  final BookStore bookStore;
  final AppPrefs prefs;

  /// 打开时预填并自动搜索的关键词（从书架搜索携带过来）。
  final String? initialQuery;

  @override
  State<SourceSearchPage> createState() => _SourceSearchPageState();
}

/// 合并后的「一本书」：同名同作者的结果聚合，保存各来源变体（保持书源顺序）。
class _MergedBook {
  final List<OnlineBookVariant> variants = [];

  /// 与搜索关键词的相关性（取各变体最高分），用于排序。
  int rank = 0;

  /// 首次出现顺序（稳定排序的兜底键）。
  int order = 0;

  SearchBook get lead => variants.first.book;

  String get title => (lead.name ?? '（未命名）').trim();

  String get author => (lead.author ?? '').trim();
}

class _SourceSearchPageState extends State<SourceSearchPage> {
  final TextEditingController _controller = TextEditingController();
  OnlineRepo? _repo;

  List<BookSource> _active = const [];
  final Map<String, SourceSearchResult> _results = {};
  bool _searching = false;
  int _searchSeq = 0;

  /// 每完成一个书源就 setState 一次，6529 个源就是 6529 次整页重建
  /// （每次还要重新合并 + 重建全部结果卡片），实测会直接卡死闪退。
  /// 这里把结果先攒在内存里，最多 400ms 刷一次 UI。
  Timer? _flushTimer;
  List<_MergedBook>? _mergedCache;
  int _doneCount = 0;
  int _rawCount = 0;

  /// 当前搜索关键词（用于结果相关性排序）。
  String _keyword = '';

  @override
  void initState() {
    super.initState();
    final q = widget.initialQuery?.trim() ?? '';
    if (q.isNotEmpty) {
      _controller.text = q;
      // 首帧后再发起搜索（避免 initState 阶段用到 context 弹提示）
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _start();
      });
    }
  }

  @override
  void dispose() {
    _flushTimer?.cancel();
    _repo?.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _scheduleFlush() {
    if (_flushTimer != null) return;
    _flushTimer = Timer(const Duration(milliseconds: 400), () {
      _flushTimer = null;
      if (!mounted) return;
      setState(() {});
    });
  }

  Future<void> _start() async {
    final key = _controller.text.trim();
    if (key.isEmpty || _searching) return;

    if (widget.store.enabled.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('还没有启用的书源，请先在「设置 → 书源管理」导入')),
      );
      return;
    }

    _repo?.dispose();
    final repo = _repo = OnlineRepo(
      store: widget.store,
      concurrency: widget.prefs.searchConcurrency,
      perSourceTimeout: Duration(seconds: widget.prefs.searchTimeout),
    );
    // 只搜「真正能搜」的源：没有 searchUrl 的仅发现源、死循环脚本源、
    // 拼不出绝对地址的源全部排除，避免它们把「搜索失败」刷到几百个。
    final targets = repo.searchableSources(
      includeJsSources: widget.prefs.searchIncludeJsSources,
    );
    if (targets.isEmpty) {
      _repo = null;
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('启用的书源都没有搜索地址，无法搜索')));
      return;
    }

    debugPrint(
      '[search] targets=${targets.length} enabled=${widget.store.enabled.length}',
    );
    final seq = ++_searchSeq;
    setState(() {
      _searching = true;
      _active = targets;
      _keyword = key;
      _results.clear();
      _mergedCache = null;
      _doneCount = 0;
      _rawCount = 0;
    });

    await repo.searchAll(
      key,
      sources: targets,
      onSourceDone: (r) {
        if (!mounted || seq != _searchSeq) return;
        _results[r.source.bookSourceUrl] = r;
        _doneCount++;
        _rawCount += r.books.length;
        _mergedCache = null;
        _scheduleFlush();
      },
    );
    if (!mounted || seq != _searchSeq) return;
    _flushTimer?.cancel();
    _flushTimer = null;
    setState(() => _searching = false);
  }

  Future<void> _searchOptions() async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('搜索设置'),
        content: StatefulBuilder(
          builder: (ctx, update) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('并发书源数：${widget.prefs.searchConcurrency}'),
              const Text(
                '4 = 最稳，6 = 均衡（推荐），8 以上更快但更容易卡顿',
                style: TextStyle(fontSize: 11),
              ),
              Slider(
                value: widget.prefs.searchConcurrency.toDouble(),
                min: 1,
                max: 32,
                divisions: 31,
                onChanged: (v) => update(
                  () => widget.prefs.setSearchOptions(
                    v.round(),
                    widget.prefs.searchTimeout,
                  ),
                ),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                value: widget.prefs.searchIncludeJsSources,
                onChanged: (v) {
                  widget.prefs.setSearchIncludeJsSources(v);
                  update(() {});
                },
                title: const Text(
                  '包含 @js 脚本书源',
                  style: TextStyle(fontSize: 13.5),
                ),
                subtitle: const Text(
                  '建议保持关闭。开启后会多搜约 1900 个 JS 源，但个别脚本会让界面卡死。',
                  style: TextStyle(fontSize: 11, height: 1.5),
                ),
              ),
              Text('单源限时：${widget.prefs.searchTimeout} 秒'),
              const Text(
                '越小搜得越快（慢站直接判超时），越大越容易搜到慢站的书',
                style: TextStyle(fontSize: 11),
              ),
              Slider(
                value: widget.prefs.searchTimeout.toDouble(),
                min: 5,
                max: 30,
                divisions: 5,
                onChanged: (v) => update(
                  () => widget.prefs.setSearchOptions(
                    widget.prefs.searchConcurrency,
                    v.round(),
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('完成'),
          ),
        ],
      ),
    );
  }

  /// 跨源合并：同名 + 同作者视为同一本书（保持书源顺序与首次出现顺序）。
  List<_MergedBook> _merged() {
    final groups = <String, _MergedBook>{};
    final order = <String>[];
    final seen = <String>{};
    for (final s in _active) {
      final r = _results[s.bookSourceUrl];
      if (r == null) continue;
      for (final b in r.books) {
        final url = (b.bookUrl ?? '').trim();
        if (url.isEmpty) continue;
        if (!seen.add('${s.bookSourceUrl}|$url')) continue;
        final key = bookMergeKey(b);
        final g = groups.putIfAbsent(key, () {
          order.add(key);
          return _MergedBook();
        });
        g.variants.add(OnlineBookVariant(r.source, b));
      }
    }
    // 相关性排序：完全匹配的书名排前；同分按来源数；再同分保持首次出现顺序。
    final list = <_MergedBook>[];
    for (final k in order) {
      final g = groups[k]!;
      g.order = list.length;
      var best = 0;
      for (final v in g.variants) {
        final s = bookRelevanceScore(v.book, _keyword);
        if (s > best) best = s;
      }
      g.rank = best;
      list.add(g);
    }
    list.sort((a, b) {
      final c = b.rank.compareTo(a.rank);
      if (c != 0) return c;
      final c2 = b.variants.length.compareTo(a.variants.length);
      if (c2 != 0) return c2;
      return a.order.compareTo(b.order);
    });
    return list;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: TextField(
          controller: _controller,
          autofocus: true,
          textInputAction: TextInputAction.search,
          onSubmitted: (_) => _start(),
          decoration: const InputDecoration(
            hintText: '搜索书名 / 作者',
            border: InputBorder.none,
          ),
        ),
        actions: [
          IconButton(
            tooltip: '搜索设置',
            icon: const Icon(Icons.tune),
            onPressed: _searching ? null : _searchOptions,
          ),
          if (_searching)
            IconButton(
              tooltip: '停止搜索',
              icon: const Icon(Icons.stop_circle_outlined),
              onPressed: () {
                _searchSeq++;
                _flushTimer?.cancel();
                _flushTimer = null;
                _repo?.dispose();
                _repo = null;
                setState(() => _searching = false);
              },
            ),
          IconButton(
            tooltip: '搜索',
            onPressed: _searching ? null : _start,
            icon: _searching
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.search_rounded),
          ),
        ],
      ),
      body: _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    if (_active.isEmpty) {
      return _IdleView(
        hasSources: !widget.store.isEmpty,
        onHintTap: () => _controller.text.isEmpty ? null : _start(),
        onOpenAiStudio: () => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => SourceDebuggerPage(
              store: widget.store,
              prefs: widget.prefs,
              initialTab: 1,
            ),
          ),
        ),
      );
    }
    final scheme = Theme.of(context).colorScheme;
    final merged = _mergedCache ??= _merged();
    final failures = <SourceSearchResult>[];
    final seenFailureUrls = <String>{};
    for (final s in _active) {
      final r = _results[s.bookSourceUrl];
      // 同一个 bookSourceUrl 在库里可能重复出现（实测有 15 组），按 URL 去重，
      // 否则弹窗里会出现同名同错的重复行。
      if (r != null && !r.ok && seenFailureUrls.add(s.bookSourceUrl)) {
        failures.add(r);
      }
    }

    // 头部固定几项，结果条用 ListView.builder 惰性构建：
    // 结果可能上千本，一次性建树会直接卡死。
    final headers = <Widget>[
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
        child: Text(
          _searching
              ? '已完成 $_doneCount / ${_active.length} 个书源 · 已找到 ${merged.length} 本'
              : '搜索完成：${merged.length} 本（原始 $_rawCount 条 · $_doneCount 个书源）',
          style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
        ),
      ),
      if (failures.isNotEmpty) _failuresNotice(context, failures),
      if (!_searching && merged.isEmpty && _doneCount == _active.length)
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 26, 20, 10),
          child: Text(
            '没有找到结果',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
          ),
        ),
    ];

    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 40),
      itemCount: headers.length + merged.length,
      itemBuilder: (context, index) {
        if (index < headers.length) return headers[index];
        return _mergedTile(context, merged[index - headers.length]);
      },
    );
  }

  /// 把错误串归到「用户能理解」的几类，避免 40 种原始报错刷屏。
  static String _failureCategory(String? error) {
    final e = error ?? '';
    if (e.contains('死循环')) return '脚本死循环（已自动跳过）';
    if (e.contains('未配置搜索地址')) return '仅发现源（本来不提供搜索）';
    if (e.contains('无效的地址')) return '书源地址或规则错误';
    if (e.contains('403')) return '站点反爬拦截（403）';
    if (e.contains('404')) return '页面不存在（404）';
    if (e.contains('405')) return '接口不接受该请求方式（405）';
    if (e.contains('451')) return '站点被地区屏蔽（451）';
    if (e.contains('429')) return '请求过于频繁（429）';
    if (e.contains('安全连接') || e.contains('Handshake')) {
      return '证书或加密握手失败';
    }
    if (e.contains('Connection refused')) return '站点已关闭（连接被拒）';
    if (e.contains('超时') || e.contains('timed out')) return '请求超时';
    if (e.contains('连接被对方中断') || e.contains('Connection')) {
      return '网络中断';
    }
    return '其它错误';
  }

  Widget _failuresNotice(
    BuildContext context,
    List<SourceSearchResult> failures,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final grouped = <String, List<SourceSearchResult>>{};
    for (final f in failures) {
      grouped.putIfAbsent(_failureCategory(f.error), () => []).add(f);
    }
    final categories = grouped.keys.toList()
      ..sort((a, b) => grouped[b]!.length.compareTo(grouped[a]!.length));

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 2),
      child: Material(
        color: scheme.surfaceContainerHighest.withValues(alpha: .5),
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => showDialog<void>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('未能返回结果的书源'),
              content: SizedBox(
                width: double.maxFinite,
                height: 420,
                // 分组 + 折叠 + 惰性构建：上千条失败一次性铺开会直接卡住弹窗。
                child: ListView.builder(
                  itemCount: categories.length,
                  itemBuilder: (ctx, i) {
                    final category = categories[i];
                    final list = grouped[category]!;
                    final shown = list.length > 20 ? list.sublist(0, 20) : list;
                    return ExpansionTile(
                      tilePadding: EdgeInsets.zero,
                      title: Text(
                        '$category · ${list.length} 个',
                        style: const TextStyle(fontSize: 13.5),
                      ),
                      childrenPadding: const EdgeInsets.only(bottom: 8),
                      children: [
                        for (final f in shown)
                          ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              f.source.bookSourceName,
                              style: const TextStyle(fontSize: 12.5),
                            ),
                            subtitle: Text(
                              f.error ?? '',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 10.5),
                            ),
                          ),
                        if (list.length > shown.length)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              '还有 ${list.length - shown.length} 个同类书源…',
                              style: TextStyle(
                                fontSize: 11,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('知道了'),
                ),
              ],
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            child: Row(
              children: [
                Icon(
                  Icons.info_outline_rounded,
                  size: 15,
                  color: scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '${failures.length} 个书源未返回结果（多为站点限制或已失效，点击看分类）',
                    style: TextStyle(
                      fontSize: 12,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _mergedTile(BuildContext context, _MergedBook m) {
    final scheme = Theme.of(context).colorScheme;
    final b = m.lead;
    final sources = m.variants
        .map((v) => v.source.bookSourceName)
        .toSet()
        .join(' / ');
    return ListTile(
      leading: _cover(context, b.coverUrl),
      title: Text(
        m.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            [
              if (m.author.isNotEmpty) m.author,
              if (m.variants.length > 1) '${m.variants.length} 个来源',
              if ((b.latestChapterTitle ?? '').isNotEmpty)
                '最新：${b.latestChapterTitle}',
            ].join(' · '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12),
          ),
          const SizedBox(height: 1),
          Text(
            sources,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 10.5, color: scheme.onSurfaceVariant),
          ),
        ],
      ),
      isThreeLine: true,
      trailing: const Icon(Icons.chevron_right_rounded, size: 20),
      onTap: () => _openMerged(context, m),
    );
  }

  void _openMerged(BuildContext context, _MergedBook m) {
    final readable = [
      for (final v in m.variants)
        if (v.source.bookInfoRule != null || v.source.tocRule != null) v,
    ];
    if (readable.isEmpty) {
      _showUnsupportedSheet(context, m);
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => OnlineBookPage(
          bookStore: widget.bookStore,
          prefs: widget.prefs,
          variants: readable,
        ),
      ),
    );
  }

  void _showUnsupportedSheet(BuildContext context, _MergedBook m) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                m.title,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                [
                  if (m.author.isNotEmpty) m.author,
                  '来源：${m.variants.map((v) => v.source.bookSourceName).toSet().join(' / ')}',
                ].join(' · '),
                style: TextStyle(
                  fontSize: 12.5,
                  color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Icon(
                    Icons.info_outline_rounded,
                    size: 16,
                    color: Theme.of(ctx).colorScheme.primary,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '该来源暂不支持在线阅读（缺少详情/目录规则）\n'
                      '可在「设置 → 书源管理」导入更完整的书源',
                      style: TextStyle(
                        fontSize: 12,
                        color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _cover(BuildContext context, String? url) {
    final placeholder = Container(
      width: 42,
      height: 58,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.primary.withValues(alpha: .12),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Icon(
        Icons.menu_book_rounded,
        size: 20,
        color: Theme.of(context).colorScheme.primary.withValues(alpha: .7),
      ),
    );
    if (url == null || url.isEmpty) return placeholder;
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Image.network(
        url,
        width: 42,
        height: 58,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => placeholder,
        loadingBuilder: (_, child, progress) =>
            progress == null ? child : placeholder,
      ),
    );
  }
}

class _IdleView extends StatelessWidget {
  const _IdleView({
    required this.hasSources,
    this.onHintTap,
    this.onOpenAiStudio,
  });

  final bool hasSources;
  final VoidCallback? onHintTap;
  final VoidCallback? onOpenAiStudio;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.auto_stories_outlined,
              size: 150,
              color: Colors.white24,
            ),
            const SizedBox(height: 16),
            Text(
              hasSources ? '输入关键词，一次搜索所有书源' : '先导入书源，或贴入小说站链接由 AI 一键生成',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13.5,
                height: 1.6,
                color: scheme.onSurfaceVariant,
              ),
            ),
            if (onOpenAiStudio != null) ...[
              const SizedBox(height: 14),
              FilledButton.tonalIcon(
                onPressed: onOpenAiStudio,
                icon: const Icon(Icons.auto_awesome_rounded, size: 18),
                label: const Text('没有想要的站点？试试 AI 一键写源'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
