# EntisGLS Godot Runtime

Godot 上的 Cotopha/EntisGLS 兼容性移植原型。当前开发重点是 Linux；原始 `.noa` 和 `yosuga.csx` 以只读方式加载，资源暂存只写入副本。

## 当前状态

- **Linux**：已实现 NOA/VFS 读取、进程内 ERISAN/ERI/MIO 解码、CSX VM 与 ADV 播放器。原生扩展缺失或不支持输入时，Linux helper 提供有限回退。标题、设置、存档和鉴赏仍以 smoke test 覆盖的行为为准，不代表所有游戏流程已经完整复现。
- **Android**：ARM64 预设生成不含游戏资源的 APK；在设备上通过系统文件选择器授权，直接读取自己的原版目录并进入原版主菜单。发布验收以当前 APK 的真机测试为准。
- **资源格式**：游戏资源不会被改写。桌面暂存只写入副本；Android 就地只读，不生成游戏副本。

## Linux 启动

从工作区根目录使用启动脚本：

```sh
./play.sh --title
./play.sh --game
./play.sh --inspector
```

也可以直接指定自己的游戏目录。播放器会读取显式路径、`YOSUGA_GAME_DIR`、`res://assets` 或 `user://game`：

```sh
godot --path godot_port res://scenes/adv_player.tscn -- \
  --title --game-dir "/path/to/YosugaGame"
```

也可不传目录参数，改用环境变量：

```sh
YOSUGA_GAME_DIR="/path/to/YosugaGame" godot --path godot_port
```

`--scenario 00_A020` 可从指定剧本启动。脚本入口和参数详见 [工作区启动脚本](../play.sh)；桌面快捷方式位于 [yosuga.desktop](../yosuga.desktop)。这些文件位于工作区根目录，不属于 `godot_port/`。

资源检测器：

```sh
./play.sh --inspector
```

## 桌面调试：暂存本地原版资源

将游戏文件无损复制到 `assets/`：

```sh
cd godot_port
./tools/stage_game_assets.sh "/path/to/YosugaGame"
```

脚本只复制需要的 `.noa` 和 `.csx` 文件；如果目标已有不同内容，会停止并要求显式传入 `--force`。脚本会检查每个目标文件的哈希，并再次检查源文件没有变化。它不解包、不转换源文件。

暂存后可从 `godot_port/` 根目录复核副本：

```sh
sha256sum --check assets/STAGED_GAME_ASSETS.sha256
```

资源暂存会复制约 2 GiB 文件（实际大小取决于游戏发行版）。原版归档不进入仓库，也不进入 Android APK；暂存后的 `assets/` 由使用者自行管理。

## Android 安装及导出

请选择 [Android ARM64 预设](export_presets.cfg)。APK 不含原作；手机端选择已解压的目录，应用记住只读授权，从原目录启动原版主菜单。请见 [Android 使用与验收说明](docs/android-porting.md)。

## 原生 Codec 构建

`tools/build_codec_extension.sh` 会将固定版本的 `arc_unpacker`、`godot-cpp` 源码和 CMake 构建树保存在项目外的 `../reference-sources/`，Linux 运行库安装到 `tools/bin/linux/`。Linux 原生构建支持 x86_64 与 ARM64；源码和构建树可用 `YOSUGA_REFERENCE_ROOT`、`YOSUGA_CODEC_SOURCE_DIR`、`YOSUGA_CODEC_BUILD_DIR` 改变位置；Android 构建使用同一组持久化源码，构建树可用 `YOSUGA_ANDROID_CODEC_BUILD_DIR` 指定。构建脚本不会把参考 SDK 源码复制进 Godot 项目，也不会把编译过程丢在 `/tmp`。

构建后用 `./tools/verify_linux_runtime.sh` 校验架构、入口符号和哈希，再运行 `godot --headless --audio-driver Dummy --path . --script res://tests/native_codec_smoke.gd` 验证扩展加载与 GDScript 接口。

MEI open 与 I/P/B 单帧解码都按输入、音频 chunk/PCM、图像和索引元数据估算 live working set，并在估算超过 256 MiB 时拒绝解码。MIO 输入副本按其实际生命周期分阶段估算；section table 最多接受 32,768 条。该值是 **estimated live working set**，不是 RSS 硬限制；allocator/RSS overhead、碎片和进程内其他资源不包含在估算中。

## 命令行回归

依赖游戏文件的 smoke test 使用本地资源目录，例如：

```sh
godot --headless --audio-driver Dummy --path godot_port \
  --script res://tests/native_title_player_smoke.gd -- \
  "/path/to/YosugaGame"
```

不需要商业资源的 VM/解析器 fixture 可以独立运行：

```sh
godot --headless --audio-driver Dummy --path godot_port \
  --script res://tests/vm_safety_smoke.gd
```

真实资源回归与跨进程存读档 runner 默认在磁盘上的 `/home` 暂存隔离副本。若容器的 `/home` 是 tmpfs，请用 `Y2K_RUN_PARENT=/绝对路径` 显式选择已存在、可写的受支持磁盘目录（如 ext4）。该目录不得在仓库、原游戏目录或 `/tmp`、`/var/tmp` 内；tmpfs、overlay 和未知文件系统仍会拒绝，不会自动选用 `TMPDIR`。

存档 smoke 使用独立的 `user://test_saves/` 目录，不应写入正式 `user://saves`。原始游戏归档应在涉及资源验证的操作前后保持相同 SHA-256。

将已核验原版的设置单独迁入或导出时，见[原版配置迁移](docs/native-config-transfer.md)。工具只输出到新目录，不覆盖现有资料。

## 无原始游戏资源的 GitHub Actions 回归

[`.github/workflows/asset-free-runtime.yml`](../.github/workflows/asset-free-runtime.yml) 在 Linux x86_64 上运行两条隔离 job：23 个显式扩展无关合成 fixture，以及构建进程内 codec 后的 2 个 native-only 合成 fixture。CI 不下载或暂存商业游戏资源；codec job 只抓取 `codec_build_sources.sh` 固定的公开源码 revisions。

Runtime CI 只保留 quick safety guards 和 full asset-free regression；不会下载或构建官方 SDK。CI 中的自研 smoke/regression 用具体断言保护存档、VM、Host、资源与渲染契约，但不证明原作行为等价。等价性以原作游戏和移植版在相同输入下的黑盒行为对照为准；目前尚无自动化差分 harness，原始游戏资源保持本机只读且不进入公开 CI。

Godot 使用官方 4.7 stable Linux x86_64 下载，并在 `tools/install_ci_godot.sh` 校验固定 SHA-256。测试 runner 不按 `*_smoke.gd` 通配：它只运行固定 allowlist，要求 `YOSUGA_GAME_DIR` 为空、拒绝 checkout 中出现 `.noa/.csx/.mei/.eri/.mio` 文件或任何 symlink，并把 `HOME`、XDG、`user://` 和日志放在 checkout 外；测试前后比较 Git 状态及所有 tracked-file SHA-256。资产扫描使用 checkout 外的临时文件收集结果，`find` 失败或临时目录指向 checkout 时 fail-closed。`tests/asset_free_ci_guard_smoke.sh` 用合成 Git 仓库验证扫描错误、受保护后缀、symlink 和临时路径拒绝逻辑。runner 允许仓库自带的 `assets/codepages/cp932.tbl`，但 `TestSupport.resolve_game_dir()` 找不到 `system/yosuga.csx` 与 `data1.noa` 时不会将其误认为游戏目录。

在没有本地原始游戏安装的干净 checkout/worktree 中可复跑：

```sh
./tests/asset_free_ci_guard_smoke.sh
./tools/install_ci_godot.sh
./tests/run_asset_free_ci_smoke.sh --extension-free

# Native-only lane；codec sources/build remain outside the project.
export YOSUGA_REFERENCE_ROOT="${RUNNER_TEMP:-/tmp}/yzk2godot-reference-sources"
export YOSUGA_CODEC_SOURCE_DIR="${RUNNER_TEMP:-/tmp}/yzk2godot-codec-sources"
export YOSUGA_CODEC_BUILD_DIR="${RUNNER_TEMP:-/tmp}/yzk2godot-codec-build"
./tools/build_codec_extension.sh
./tools/verify_linux_runtime.sh
./tests/run_asset_free_ci_smoke.sh --native-codec
```

安装脚本和该 workflow 固定为 Linux x86_64/Godot 4.7；这里不代表 ARM64/Android CI，也不替代需要用户提供只读真实资源的端到端 smoke。ARM64 本地复跑可跳过 x86_64 安装器，改为 `GODOT_BIN=/path/to/native-godot-4.7 ./tests/run_asset_free_ci_smoke.sh --extension-free`；`--native-codec` 还要求先构建同架构扩展。

## 构建 Linux 辅助程序

```sh
YOSUGA_DEPS_PREFIX=/path/to/dependencies/usr \
  ./tools/build_arc_unpacker.sh
```

Linux helper 的构建输出放在非隐藏目录 `tools/bin/linux/`。Godot 能将这些文件纳入资源导出，但 PCK 中的副本不是操作系统可执行文件；外部 sidecar 限制见下文。依赖来源和许可证记录见 [LICENSES.md](LICENSES.md)。

### Linux 导出包与外部辅助程序

`erisan_decode` 是仅在原生 ERISAN 解码不可用时使用的 Linux 回退 ELF；正常播放优先使用进程内 GDExtension。`arc_unpacker` 不再是 ERI/MIO 播放回退，只供可选的 `native_codec_differential_smoke.gd` 做参考对照。需要 sidecar 时，运行时从开发目录的 `tools/bin/linux/`、独立导出程序旁的 `tools/bin/linux/`，或 `YOSUGA_ERISAN_DECODER` 指定的绝对路径解析 `erisan_decode`；找不到时相应回退会明确失败。

PCK 中的 `res://` 资源不会自动解包成可执行文件。工程目前没有 Linux 导出 preset 或 sidecar 自动部署流程，也没有验证“导出为 PCK 后运行外部 ELF”的闭环。若由系统 Godot 加载独立 PCK，请把 helper 放在普通文件系统路径，并显式设置对应环境变量；不能依赖 `globalize_path("res://...")` 将 PCK 内容转换为可执行路径。
