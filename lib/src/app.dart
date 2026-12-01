import 'data/persistence.dart';

import 'package:flutter/material.dart';
import 'data/pet_guide.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/database/sakura_database.dart';
import 'core/providers/app_providers.dart';
import 'data/book_store.dart';
import 'data/pet_store.dart';
import 'data/prefs.dart';
import 'data/stats_store.dart';
import 'source/source_store.dart';
import 'source/webview_engine.dart';
import 'theme/app_theme.dart';
import 'ui/agreement_gate.dart';
import 'ui/ai_chat_page.dart' show kAiChatActive;
import 'ui/home_page.dart';
import 'ui/splash_gate.dart';
import 'ui/widgets/gyro_halo_overlay.dart';
import 'ui/widgets/pet_guide_overlay.dart';
import 'ui/widgets/pet_overlay.dart';

class SakuraApp extends StatelessWidget {
  const SakuraApp({
    super.key,
    required this.prefs,
    required this.store,
    required this.sourceStore,
    required this.statsStore,
    required this.petStore,
    this.database,
    this.initialStorageGranted,
    this.storagePermissionFuture,
  });

  final AppPrefs prefs;
  final BookStore store;
  final SourceStore sourceStore;
  final StatsStore statsStore;
  final PetStore petStore;
  final SakuraDatabase? database;
  final bool? initialStorageGranted;
  final Future<bool>? storagePermissionFuture;

  @override
  Widget build(BuildContext context) {
    return ProviderScope(
      overrides: [
        if (database != null)
          sakuraDatabaseProvider.overrideWithValue(database),
        bookStoreProvider.overrideWith((_) => store),
        prefsProvider.overrideWith((_) => prefs),
        sourceStoreProvider.overrideWith((_) => sourceStore),
        statsStoreProvider.overrideWith((_) => statsStore),
        petStoreProvider.overrideWith((_) => petStore),
      ],
      child: AnimatedBuilder(
        animation: prefs,
        builder: (context, _) {
          return MaterialApp(
            title: '轻读',
            debugShowCheckedModeBanner: false,
            // 帧率浮层：设置页「性能」卡片可开，用来当场看真实帧率
            showPerformanceOverlay: prefs.showPerformanceOverlay,
            // 根导航键：全局覆盖层（）用它打开面板（覆盖层 context 无 Navigator）
            navigatorKey: kRootNavigatorKey,
            // 路由观察者：引导锚点靠它感知「被其它页面盖住 / 重新露出」，
            // 从而支持跨页引导（放大镜 → 搜索页 → 返回 → 书架「＋」）
            navigatorObservers: [guideRouteObserver],
            theme: SakuraTheme.build(prefs.accent, Brightness.light),
            darkTheme: SakuraTheme.build(prefs.accent, Brightness.dark),
            themeMode: prefs.themeMode,
            // 隐藏 WebView 宿主：在线书正文渲染用（1×1 像素，仅被使用时构建）；
            // 全局悬浮叠加在所有页面之上（开屏 / 权限页隐藏，阅读器内自动隐藏）；
            // 彩蛋层（全黑锁定）在最顶层；激活时拦截返回键，只有重启才能恢复
            builder: (context, child) => WebViewEngineHost(
              child: Stack(
                    children: [
                      child ?? const SizedBox.shrink(),
                      // 精简版：已移除陀螺仪光晕装饰
                      // 精简版：已移除桌宠 / 看板娘引导 / 彩蛋层
                      AnimatedBuilder(
                        animation: Listenable.merge([
                          persistenceFailures,
                          restoredDataAwaitingRestart,
                        ]),
                        builder: (context, _) =>
                            persistenceFailures.value.isEmpty &&
                                !restoredDataAwaitingRestart.value
                            ? const SizedBox.shrink()
                            : Positioned(
                                top: 0,
                                left: 0,
                                right: 0,
                                child: SafeArea(
                                  child: Material(
                                    color: Color(0xFFFFE0B2),
                                    child: Padding(
                                      padding: EdgeInsets.all(10),
                                      child: Text(
                                        restoredDataAwaitingRestart.value
                                            ? '备份已恢复，请关闭并重新打开应用后继续使用。'
                                            : '部分数据尚未保存，请检查存储空间后重试。读取失败的原文件已保留。',
                                        style: TextStyle(
                                          color: Color(0xFF3E2723),
                                          fontSize: 13,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                      ),
                    ],
                  ),
            ),
            // 首启条款：开屏之后、进入书架之前弹出（同意后写入设置，仅首启一次）
            home: AgreementGate(
              prefs: prefs,
              child: SplashGate(
                enabled: prefs.showSplashAnimation,
                duration: const Duration(milliseconds: 2400),
                customImagePath: prefs.customSplashPath,
                child: HomePage(
                  store: store,
                  prefs: prefs,
                  sourceStore: sourceStore,
                  statsStore: statsStore,
                  initialStorageGranted: initialStorageGranted,
                  storagePermissionFuture: storagePermissionFuture,
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}