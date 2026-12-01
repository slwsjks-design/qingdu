<div align="center">

<img src="docs/images/logo.png" width="180" alt="轻读 Logo"/>

# 轻读 · QingDu

**轻量、流畅、无广告的开源小说阅读器。**

支持本地 TXT / EPUB 精排、阅读 3.0 书源、离线语音朗读、AI 伴读与多端备份。

<p>
  <a href="https://github.com/slwsjks-design/qingdu/releases/latest"><img src="https://img.shields.io/badge/Release-v2.3.0-2E6FB7?style=flat-square&logo=github" alt="Release v2.3.0"/></a>
  <a href="https://github.com/slwsjks-design/qingdu/actions/workflows/ci.yml"><img src="https://github.com/slwsjks-design/qingdu/actions/workflows/ci.yml/badge.svg" alt="CI"/></a>
  <img src="https://img.shields.io/badge/Android-8.0%2B%20(API%2026)-3DDC84?style=flat-square&logo=android&logoColor=white" alt="Android 8.0+"/>
  <img src="https://img.shields.io/badge/Flutter-3.47%2B-02569B?style=flat-square&logo=flutter" alt="Flutter 3.47+"/>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-GPL--3.0-7c3aed?style=flat-square" alt="License GPL-3.0"/></a>
</p>

<p>
  <a href="#features">核心特性</a> ·
  <a href="#sources">书源与规则</a> ·
  <a href="#tts">听书</a> ·
  <a href="#ai">AI 伴读</a> ·
  <a href="#download">下载</a> ·
  <a href="#diff">与上游差异</a> ·
  <a href="#build">本地构建</a> ·
  <a href="#credits">引用致谢</a> ·
  <a href="https://linux.do">LINUX DO</a>
</p>

</div>

---

<a id="features"></a>

## 核心特性

### 本地阅读与排版

- TXT：自动探测 UTF-8 / UTF-16 / GBK 编码，智能切章。
- EPUB：提取插图、SVG 图片与 Base64 图片，支持高清预览。
- 排版：分页 / 滚动、段间距、两端对齐、字号 / 行距 / 字距 / 页边距微调。
- 预设：番茄舒朗 / QQ 紧凑 / 纸书经典 / 护眼大字。
- 段首缩进：源文本行首的全角 / 半角空白统一归一为两格，修复「只缩进一格」的错位。
- 辅助：书内搜索、关键词高亮、批注划线、金句分享卡、X-Ray 人物图谱。

### 书架与文件管理

- 网格 / 小图 / 列表 / 大封面 / 立体书架五种样式。
- 分组、批量管理、编辑书籍信息、拖拽排序。
- 本地 ZIP 备份恢复、WebDAV（坚果云 / Nextcloud / 群晖）。
- 支持导入阅读（Legado）书架与进度备份。

---

<a id="sources"></a>

## 阅读 3.0 书源与规则

- 兼容 Legado 3.0 书源 JSON。
- 内置 QuickJS-NG，支持 `@js:` 规则与动态 URL。
- 并发搜索、聚合同名结果、流式换源、书源体检。
- 可导出已缓存章节为本地 TXT。

公开仓库只放应用源码。内置的书源、净化规则与在线朗读引擎清单放在独立的数据包仓库：

- **数据包仓库**：https://github.com/slwsjks-design/qingdu-resources
- 把该仓库的三个 JSON 放进 `assets/sources/` 即可构建出「内置版」
- 这样应用源码保持干净，同时「内置版」也能由公开内容完整复现

---

<a id="tts"></a>

## 听书与语音

- 内置 sherpa-onnx + VITS 中文离线语音模型。
- 支持按需下载更多语音包。
- AI 分角色朗读：旁白与对白区分音色 / 音调。
- 支持系统 TTS 与 MultiTTS 等第三方引擎。
- 在线朗读引擎（HTTP TTS）：兼容阅读 3.0 的 URL 模板引擎，支持 `{{speakText}}`、`{{java.encodeURI(...)}}` 与算术模板，可直接播放 `data:` / base64 音频响应。

四类引擎（系统默认 / 指定系统引擎 / 内置离线语音 / 在线 HTTP）的区别与选择顺序，详见 **[听书与语音使用说明](docs/TTS使用说明.md)**。
- 定时停播、自动翻页同步、后台预合成下一段音频。

---

<a id="ai"></a>

## AI 伴读

AI 伴读支持云端 API 与端侧离线推理两种模式。

- 云端：OpenAI / DeepSeek / Gemini / Kimi / Ollama。
- 端侧：Qwen3-0.6B、Qwen3.5-0.8B、LFM2.5-1.2B、Qwen3.5-2B、Gemma 4 E2B。
- 密钥使用 Android Keystore AES-GCM 加密保存。
- 阅读上下文可按开关附带，也可关闭。

---

<a id="download"></a>

## 下载与更新

前往 [Releases](https://github.com/slwsjks-design/qingdu/releases/latest) 下载 APK。

- 当前版本：`2.3.0`
- Android：8.0 / API 26 及以上
- 检查更新仓库：`https://github.com/slwsjks-design/qingdu/releases/latest`

应用内「当前版本」与「检查新版本」均使用上述仓库信息。

---

<a id="build"></a>

## 本地构建

环境要求：Flutter 3.47+（Dart 3.13+）、Android SDK（API 26+）、JDK 17+。

```bash
flutter pub get
dart format --output=none --set-exit-if-changed lib test
flutter analyze
flutter test

# 单 ABI（体积最小，绝大多数手机都是 arm64）
flutter build apk --release --target-platform android-arm64

# 需要同时出多个 ABI 时改用（产物为 app-arm64-v8a-release.apk 等）
flutter build apk --release --split-per-abi
```

目录结构：

```text
lib/src/
├── core/       # 数据库、安全存储、基础组件
├── data/       # 书架、TXT/EPUB 解析、分页、TTS、在线朗读引擎、模型目录
├── features/   # 阅读器、批注、AI 伴读、书源工具
├── platform/   # Android 原生桥接
├── source/     # Legado 3.0 书源引擎
├── theme/      # 中性灰蓝主题与护眼配色
├── ui/         # 书架、发现、最近、阅读器、设置
└── util/       # 编码、文本、高亮与异步工具
```

---

<a id="diff"></a>

## 与上游 Sakura Read 的差异

轻读基于 [Sakura Read](https://github.com/akira399/sakura-read) 精简而来。本仓库相对上游做的取舍：

- 移除桌宠、看板娘、小樱互动、养成、彩蛋与陀螺仪光晕等角色化模块。
- 应用名、图标、主题与文案统一为中性化的「轻读」。
- 重构正文段首缩进：行首空白统一归一为两格，修复源文本自带一格缩进时的错位。
- 搜索稳定性：结果刷新节流、结果列表惰性构建、换源让出事件循环、脚本死循环检测。
- `@js` 脚本书源默认不参与全网搜索。这类脚本在主线程同步执行且无法中断，个别脚本会让界面卡死；需要时可在「搜索设置」里手动开启。
- 新增在线朗读引擎（HTTP TTS）。
- 公开仓库只保留源码；内置书源、净化规则、在线引擎清单等资源按发布包单独分发。

---

<a id="credits"></a>

## 引用致谢

| 项目 / 作者 | 地址 | 说明 |
| --- | --- | --- |
| **Sakura Read（原项目）** | [akira399/sakura-read](https://github.com/akira399/sakura-read) | 原始项目框架、阅读器与书源解析实现来源 |
| **Legado（阅读 3.0）** | [gedoor/legado](https://github.com/gedoor/legado) | 书源 JSON 规则生态与备份格式参考 |
| **legado-with-MD3** | [HapeLee/legado-with-MD3](https://github.com/HapeLee/legado-with-MD3) | Material 3 阅读器交互参考 |
| **AzukiReader** | [AzukiPann/AzukiReader](https://github.com/AzukiPann/AzukiReader) | 立体书架与滚动物理灵感 |
| **Wenku8_Flutter** | [P5UEDGK/Wenku8_Flutter](https://github.com/P5UEDGK/Wenku8_Flutter) | 书架视觉与动效参考 |
| **霞鹜文楷 Lite** | [lxgw/LxgwWenKai-Lite](https://github.com/lxgw/LxgwWenKai-Lite) | 默认中文字体，SIL OFL-1.1 |

---

## 社区

本项目在 [LINUX DO](https://linux.do) 社区交流与推广。

---

## 说明与许可证

- 轻读是阅读工具，内容来自本地文件或用户自行配置的书源。
- 请支持正版阅读。
- 源代码遵循 GNU GPL-3.0，详见 [LICENSE](LICENSE)。

<div align="center">

<img src="docs/images/logo.png" width="110" alt="轻读 Logo"/>

**如果轻读陪你静静多读完了几章书，欢迎点亮一颗 ⭐️ Star 支持项目！**

</div>