# Urgal — Universal Retro Galgame Abstraction Layer (Godot 4.7)

**Urgal** 是一个面向经典日系视觉小说 / AVG / 音游混合引擎的 **Godot 4.7 多引擎中间层与统一运行时宿主**（ScummVM 思路），采用 **四层解耦架构** + **零依赖 C++20 原生编解码总线（GDExtension）**。

## 架构概览

- **Layer 0 — Core Services (`addons/urgal_core/`)**：`UrgalVFS`（只读分层虚拟文件系统）、`Cp932Decoder`（Shift-JIS 解码）、`UrgalSampleAudioClock`（采样级音频时钟，支持 88,200 units/s 音游精度）、`UrgalLayerCompositor`（统一 2D 图层与 Shader 后处理合成器）、`UrgalInputBus`（ADV + 7 键音游输入总线）、`UrgalSaveSandbox`（原子化隔离存档沙盒）。
- **Layer 1 — Native Codec Bus (`native/`)**：纯 C++20 + 官方 Godot 4.7 `gdextension_interface.h` 零外部依赖原生扩展（`liburgal_native.so`），已内置 Kogado Hy 全家桶（`HyPack v3`、`CRC-16/0x8408`、`Cocotte`、`Mariel LZSS`、`NotCoding`、`TRangeEncode/Decode`、`OKI MSM6258 ADP1`）。
- **Layer 2 — Engine Contract (`addons/urgal_core/engine/`、`native/include/urgal_core_api.h`)**：`UrgalEngine` Core API v1.0 与 `UrgalEngineRegistry` 多引擎自动探测器。
- **Layer 3 — Engine Plugins (`engines/`)**：
  - `engines/kogado_hy/`：工画堂 Hy 引擎完整垂直切片（*Symphonic Rain* `SR01` 脚本虚拟机、`Stageu` 640×480 舞台、`Musicu` 音游判定与 `+96` 满槽计分、`Sreffect` 雨滴/水波纹/光晕 Shader、`SRSys.sav` & `SR%02d.sav` 存档编解码）。
  - `engines/entis_gls/`：`SMlc666/entis-gls-godot`（Cotopha/EntisGLS）第二引擎适配器与自动探测验证。
  - `engines/siglus/`：Siglus 家族适配器与专属渲染、音频、输入。可选 Rust Core（`native/cores/siglus/`）承载 Siglus、RealLive、AVG32；UK2 当前明确返回不支持，不提供占位画面。使用边界见 [Siglus 集成](docs/SIGLUS_INTEGRATION_REVIEW.md)。
  - `engines/ethornell/`：Ethornell/BURIKO 原生宿主，复用 Rust Core V1、VFS、音频、输入与 CPU 显示接口；当前仅有无商业资源的普通启动验收，具体边界见 [Ethornell 集成](native/cores/ethornell/README.md)。


## 单仓开发：三个入口，一份共享实现

| 入口 | 项目和源码 |
| --- | --- |
| Urgal 统一宿主 | 根 Godot 项目，`scenes/urgal_main.tscn` |
| Kogado HY 独立播放器 | 同一 Godot 项目的 `scenes/main.tscn`；`./play.sh /path/to/SR` |
| EntisGLS Linux / Android | 独立 Godot 项目 [`apps/entis/godot_port`](apps/entis)，保留原入口和导出配置；可选 [Urgal 宿主](docs/entis-hosted-player.md) |

`engines/kogado_hy/` 和根 `native/` 是两种 Hy 入口的唯一实现。
Urgal Core 只在根 `addons/urgal_core/` 维护；从根目录运行
`python3 tools/prepare_entis.py`，把核心生成到 Entis 的独立资源路径中。
生成目录不提交、不是软链接。Entis 原有入口、构建和 Android 验收见
[Entis README](apps/entis/README.md)。桌面 Urgal 宿主已通过合成 CSX 执行验收，
[统一 Android ARM64 宿主](docs/android-host.md) 使用系统文件夹选择器和独立存档空间。CI 证明构建与软件测试，具体版本的真机测试结果另记。

从干净检出运行 `bash tools/run_urgal_asset_free_ci.sh /path/to/godot`，
可在无商业资源的情况下重跑共享原生测试和运行时冒烟检查。需 CMake、C++20 编译器、Python 3 和 FFmpeg。原版资源、运行
结果和存档留在仓库外。三仓历史保留，旧仓的默认分支无需改动才能验证迁移。

## 逆向证据与兼容性

从[逆向文档索引](docs/REVERSE_ENGINEERING.md)查找原版证据和移植回归。兼容修复与其证据随同一仓库版本维护。

## Hy 存档备份

新建或覆盖保存后，只需备份对应槽位的 `SR00.sav`（其他槽位的编号不同）。
这个文件可在使用相同游戏脚本的 Urgal 环境中恢复，但不能直接给原版 EXE 读取。
旧 Urgal 存档如果还带 `*.urgal`，在重新保存之前请把两份文件一起保留，
仅加载不会修改旧档。共享解锁与设置不在单个剧情槽位里。

## 快速构建与验证

```bash
# 1. 编译 C++20 原生 GDExtension 与单元测试（CMake 3.20+、g++ 12+，无需 godot-cpp）
./native/build_linux.sh

# 2. 运行 C++20 原生编解码测试（传入正版游戏目录可全量验证实机包体）
./native/build/test_hy_codec "/path/to/SymphonicRain/SR"

# 3. 运行 Godot 4.7 无头回归测试套件
URGAL_SR_DIR="/path/to/SymphonicRain/SR" ./tools/run_tests.sh /path/to/Godot_v4.7-stable_linux.x86_64

# 4. 桌面启动后点 Open game folder…，选择游戏目录；也可用下一行的命令行方式直达
/path/to/Godot_v4.7-stable_linux.x86_64 --path .
# 或
/path/to/Godot_v4.7-stable_linux.x86_64 --path . -- --game-dir="/path/to/SymphonicRain/SR"
```


CMake 是 Urgal 原生目标、编解码器和测试的统一定义。`build_linux.sh`、
`build_android.sh` 与可选的 xmake 入口调用同一组目标。默认用标量实现；
显式设置 `URGAL_CODEC_USE_HIGHWAY=ON` 时必须使用可发现的 Highway CMake 包，
不会静默切回标量。运行原生测试：`ctest --test-dir native/build --output-on-failure`。

根扩展按 Godot **4.7** 绑定，提供 Linux x64、Windows x64、Android arm64
和 macOS 动态库位置。macOS 的加载路径不代表已有该平台发布包或真实设备验收。
Windows 可用 `cmake -S native -B build/native-win -A x64` 配置并构建
`urgal_native`，再将 Release 的 `urgal_native.dll` 放至 `native/bin/windows/`。
Windows 下完整的 Entis 托管播放器还需 YzkCodec；可使用现有的
`tools/runtime_compare/windows_entis_codec/prepare.ps1 -Root <新的工作目录> -PrepareHostedRuntime`
同时构建必需的 Urgal 原生桥与 Entis codec，再运行
`python tools/prepare_entis_player.py --windows-codec <工作目录>/build/Release/yzk_codec.dll`。
原生桥缺失时不以删除旧文件的方式回退存档提交。

公用流水线、手动运行方式与旧工作流的复现路径见 [CI 入口](docs/CI.md)。

## 版权与清洁室声明
本仓库仅包含清洁室（Clean-Room）实现的引擎代码与文档，**不包含任何原版游戏版权资产**，并由 `tools/asset_free_ci_guard.sh` 在 CI 中强制校验。
