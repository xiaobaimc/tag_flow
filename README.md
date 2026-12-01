# 🏷️ Tag Flow

<div align="center">

### 基于 Flutter 构建的跨平台本地音频元数据补全与标签编辑工具

<!-- 技术与协议胶囊徽章 -->
<p align="center">
  <a href="https://flutter.dev/"><img src="https://img.shields.io/badge/Flutter-3.50%2B-blue?logo=flutter" alt="Flutter" /></a>
  <img src="https://img.shields.io/badge/Platforms-Windows%20%7C%20Linux-brightgreen" alt="Platforms" />
  <img src="https://img.shields.io/badge/lang-Rust-orange?logo=rust" alt="Rust" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-Apache%202.0-lightgrey" alt="License" /></a>
</p>

</div>


## 🎵 配套播放器推荐

本项目是 **[Myune Music](https://github.com/xiaobaimc/myune_music)** 的附属音频标签小工具，旨在配合本地音乐库整理使用，写入的标签与歌词格式（包括增强型逐字 LRC 与 `awlrc` 格式）均可直接在 **Myune Music** 中开箱即用。

如果你正在寻找一款清爽好用的跨平台本地音乐播放器，欢迎试试 **[Myune Music](https://github.com/xiaobaimc/myune_music)** ✨

---

## ✨ 特性

* 💻 支持 **Windows / Linux** 双平台
* 🔍 并行检索 **网易云音乐 / QQ 音乐 / 酷狗音乐** 三大平台，综合标题、歌手、专辑与时长自动计算置信度排序
* ⚡ 支持 **一键自动补全**：高置信度曲目自动写入，低置信度曲目自动标记「待挑选」交由人工确认，缺失封面或歌词时自动跨平台兜底
* ✏️ 全功能标签编辑器：支持标题、艺术家、专辑、专辑艺术家、年份、音轨号、光盘号、流派、作曲、备注、封面与歌词的精细编辑，支持字段差异高亮与单字段还原
* 📋 支持 **多选批量编辑**：可一次性统一修改多首曲目的公共标签与封面
* 🖼️ 封面管理：支持在线获取、本地选择、直接拖入图片替换，以及点击原图缩放预览
* 📝 多种歌词写入支持：**标准行级 LRC**、**增强型逐字 LRC**、**awlrc 格式**，可自由选择写入音频内置标签或同目录同名 `.lrc` 文件
* 🖱️ 支持直接将音频文件或文件夹拖入窗口导入，自动保存工作台曲目列表与写入配置
* 🔎 列表支持按状态筛选（全部 / 缺标签 / 待挑选 / 未保存）与多词模糊搜索
* 🎨 使用 [Material 3](https://m3.material.io/) 组件与配色，支持浅色 / 深色 / 跟随系统及自定义主题色
* ⌨️ 完善的工作台快捷键支持

## 📸 软件截图

<div align="center">

### 浅色模式
<img src="screenshot/08932828c70a8f89928636ff3035470b.png" alt="Tag Flow 浅色模式主界面" width="800" />

</div>

<div align="center">

### 深色模式
<img src="screenshot/a97342df2fe7901fafa62cff0cbd73c1.png" alt="Tag Flow 深色模式主界面" width="800" />

</div>

---

## 🌐 匹配与歌词

### 匹配依据与策略

软件会优先读取曲目当前的 **标题 + 艺术家**（包括编辑器中尚未保存的草稿）进行检索；若二者任一缺失，则自动回退至 **文件名**（兼容 `歌手 - 歌名` 与 `歌名 - 歌手` 等命名形式）进行匹配。

* 默认仅补全缺失字段，不会覆盖音频中已有内容
* 如需替换原有标签、封面或歌词，可在右上角「设置 → 批量写入策略」中开启 **覆盖已有标签**

### 歌词写入格式

可在「设置 → 歌词格式」中选择写入格式：

| 格式 | 说明 |
| --- | --- |
| **标准行级 LRC**（默认） | 通用行级时间轴格式，兼容绝大多数本地与车载播放器 |
| **增强型逐字 LRC** | 行内嵌逐字时间戳（`[mm:ss.xxx]<mm:ss.xxx>词<mm:ss.xxx>`），支持卡拉 OK 式逐字高亮 |
| **awlrc 格式** | 头部附带逐字 / 翻译 / 罗马音扩展载荷，正文仍保留标准行级 LRC，兼顾通用兼容性与逐字效果 |

### 歌词写入位置与附加选项

* **写入位置**：支持 **仅写入内置标签**（默认）、**仅写入同名 `.lrc` 文件**、**同时写入内置标签与 `.lrc` 文件**
* **附加选项**：支持开关 **合并翻译歌词**、**合并罗马音** 以及 **过滤歌词元信息**（自动剔除词曲、编曲、版权声明等头尾行）

> 外置 `.lrc` 文件将使用 **UTF-8** 编码，与音频文件同名并保存在同一目录

---

## 📦 支持的音频格式与元数据

底层基于 [lofty-rs](https://github.com/serial-ata/lofty-rs)（`0.25.5`）实现本地元数据读写，共支持以下 12 种音频容器格式：

| 文件格式 | 扩展名 | 主写入标签 | 只读附属标签 |
| --- | --- | --- | --- |
| FLAC | `.flac` | `Vorbis Comments` | `ID3v2` |
| MPEG (MP3 / MP2 / MP1) | `.mp3`, `.mp2`, `.mp1` | `ID3v2` | - |
| MP4 / M4A | `.m4a`, `.mp4`, `.m4b`, `.m4p`, `.m4r` | `iTunes ilst` | - |
| AAC (ADTS) | `.aac` | `ID3v2` | - |
| Ogg Vorbis | `.ogg` | `Vorbis Comments` | - |
| Opus | `.opus` | `Vorbis Comments` | - |
| Speex | `.spx` | `Vorbis Comments` | - |
| WAV | `.wav`, `.wave` | `ID3v2` | - |
| AIFF | `.aiff`, `.aif`, `.afc`, `.aifc` | `ID3v2` | - |
| APE | `.ape` | `APE` | `ID3v2` |
| WavPack | `.wv` | `APE` | - |
| MPC (Musepack) | `.mpc`, `.mp+`, `.mpp` | `APE` | `ID3v2`, `ID3v1` |

> 标注为「只读附属标签」的格式仅用于读取，写入时会自动落盘至对应容器的主可写标签，避免损坏文件或触发不兼容错误

---

## ⌨️ 快捷键

| 快捷键 | 功能 |
| --- | --- |
| `Ctrl + S` | 保存当前曲目修改 |
| `Ctrl + Shift + S` | 保存全部未保存修改 |
| `Ctrl + F` | 聚焦曲目搜索框 |
| `Ctrl + Enter` | 当前曲目匹配并预览 |
| `Alt + ↑ / ↓` | 切换上 / 下一首曲目 |
| `Ctrl + A` | 全选当前筛选列表 |
| `Delete` | 从列表移除所选曲目（不删除本地文件） |
| `Ctrl / Shift + 点击` | 列表多选批量编辑 |

---

## 🚀 从源码构建

### 环境要求

* 安装 **Rust** 环境
* 安装 **Flutter SDK**，**Dart** 版本需 ≥ 3.14.0，**Flutter** 版本需 ≥ 3.50.0

### 安装依赖

```bash
flutter pub get
```

### 启动项目

```bash
flutter run
```

### 构建项目

```bash
flutter build windows --release # 或对应平台名
```

---

## 🧱 使用的依赖

| 插件 | 功能 |
| --- | --- |
| [lofty-rs](https://github.com/serial-ata/lofty-rs) | 读取与写入音频元信息 |
| [flutter_rust_bridge](https://pub.dev/packages/flutter_rust_bridge) | Flutter 与 Rust 桥接 |
| [window_manager](https://pub.dev/packages/window_manager) | 窗口与自绘标题栏控制 |
| [desktop_drop](https://pub.dev/packages/desktop_drop) | 音频文件、文件夹与封面拖放导入 |
| [file_picker](https://pub.dev/packages/file_picker) | 本地音频文件与目录选择 |
| [shared_preferences](https://pub.dev/packages/shared_preferences) | 配置、主题与曲目列表持久化 |

更多依赖请查看 [pubspec.yaml](pubspec.yaml)

## 📄 许可证

本项目使用 **Apache License 2.0** 开源许可协议
详细内容请查看根目录下的 [LICENSE](LICENSE) 文件

### 第三方开源许可

本项目参考并使用了以下开源项目的相关实现，完整许可文本亦可在应用内「设置 → 开源许可证」中查看：

| 项目 | 许可证 | 版权归属 |
| --- | --- | --- |
| [lyricGeter](https://github.com/WisteriaZy/lyricGeter) | MIT License | Copyright (c) 2026 大触紫衣 |
| [Lyricify-Lyrics-Helper](https://github.com/WXRIW/Lyricify-Lyrics-Helper) | Apache License 2.0 | Copyright 2023 XY Wang, WXRIW |


## ⚠️ 免责声明与版权说明 (Disclaimer)

1. **仅限元数据**：本项目仅用于获取和展示歌曲的基础元数据（包括但不限于歌词、专辑封面、艺术家、标题、专辑名等），**不涉及任何实际音频流、音频文件的获取、解析、播放或下载**。
2. **版权归属**：通过本项目获取的所有歌词、封面及相关文本信息，其版权均归酷狗音乐、QQ音乐、网易云音乐及原版权方所有。本项目不存储、不分发任何第三方平台数据。
3. **使用范围**：本项目为个人开源技术项目，仅供技术学习、交流及个人合法本地音乐库的元数据整理使用，**严禁用于任何商业用途**或恶意高频请求。
4. **无关联与免责**：本项目与上述音乐平台无任何官方关联或合作关系。使用本项目所产生的一切后果均由使用者自行承担，作者不承担任何法律责任。

> **注**：本仓库的开源协议仅适用于项目自身的源代码，不适用于任何第三方平台的数据与接口。