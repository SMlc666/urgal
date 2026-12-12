# Urgal — Universal Retro Galgame Abstraction Layer (Godot 4.7)

**Urgal** 是一个面向经典日系视觉小说 / AVG / 音游混合引擎的 **Godot 4.7 多引擎中间层与统一运行时宿主**（ScummVM 思路），采用 **四层解耦架构** + **零依赖 C++20 原生编解码总线（GDExtension）**。

## 架构概览

- **Layer 0 — Core Services (`core/`)**：`UrgalVFS`（只读分层虚拟文件系统）、`Cp932Decoder`（Shift-JIS 解码）、`UrgalSampleAudioClock`（采样级音频时钟，支持 88,200 units/s 音游精度）、`UrgalLayerCompositor`（统一 2D 图层与 Shader 后处理合成器）、`UrgalInputBus`（ADV + 7 键音游输入总线）、`UrgalSaveSandbox`（原子化隔离存档沙盒）。
- **Layer 1 — Native Codec Bus (`native/`)**：纯 C++20 + 官方 Godot 4.7 `gdextension_interface.h` 零外部依赖原生扩展（`liburgal_native.so`），已内置 Kogado Hy 全家桶（`HyPack v3`、`CRC-16/0x8408`、`Cocotte`、`Mariel LZSS`、`NotCoding`、`TRangeEncode/Decode`、`OKI MSM6258 ADP1`）。
- **Layer 2 — Engine Contract (`core/engine/`)**：`UrgalEngine` Core API v1.0 与 `UrgalEngineRegistry` 多引擎自动探测器。
- **Layer 3 — Engine Plugins (`engines/`)**：
  - `engines/kogado_hy/`：工画堂 Hy 引擎完整垂直切片（*Symphonic Rain* `SR01` 脚本虚拟机、`Stageu` 640×480 舞台、`Musicu` 音游判定与 `+96` 满槽计分、`Sreffect` 雨滴/水波纹/光晕 Shader、`SRSys.sav` & `SR%02d.sav` 存档编解码）。
  - `engines/entis_gls/`：`SMlc666/entis-gls-godot`（Cotopha/EntisGLS）第二引擎适配器与自动探测验证。

## 快速构建与验证

```bash
# 1. 编译 C++20 原生 GDExtension 与单元测试（仅需 g++ 12+，无需 godot-cpp）
./native/build_linux.sh

# 2. 运行 C++20 原生编解码测试（传入正版游戏目录可全量验证实机包体）
./native/build/test_hy_codec "/path/to/SymphonicRain/SR"

# 3. 运行 Godot 4.7 无头回归测试套件
URGAL_SR_DIR="/path/to/SymphonicRain/SR" ./tools/run_tests.sh /path/to/Godot_v4.7-stable_linux.x86_64

# 4. 启动多引擎统一宿主
/path/to/Godot_v4.7-stable_linux.x86_64 --path . -- --game-dir="/path/to/SymphonicRain/SR"
```

## 版权与清洁室声明
本仓库仅包含清洁室（Clean-Room）实现的引擎代码与文档，**不包含任何原版游戏版权资产**，并由 `tools/asset_free_ci_guard.sh` 在 CI 中强制校验。
