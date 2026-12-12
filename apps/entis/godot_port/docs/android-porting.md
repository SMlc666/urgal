# Android 触屏版：导入、构建与验收

Android 预设导出的是 **ARM64 运行时**，不包含游戏本体、原版字体、现成存档或商业资源。游戏内的标题、剧情、菜单和弹窗仍由原版 CSX / HostWindow / HostSprite 驱动。首次导入界面是 Android 设置页，不是自建的游戏菜单。

## 安装之后

1. 在手机本机存储解压自己的游戏，打开应用，选择含 `data1.noa` 和 `system/` 的目录，而不是 ZIP，也不是 `system/` 本身。
2. 系统文件选择器授予这个目录的只读权限，应用验证资源后进入原版主菜单。不复制游戏文件，不申请全盘访问权限。
3. 下次启动会使用记住的目录授权。如果移动文件、拔出存储设备或撤销权限，应用会提示重新选择，不会改用旧副本。

只读检查涉及 `data1.noa`、`data2.noa`、`sound.noa`、`voice.noa`、`system/frame.noa`、`system/option.noa`、`system/title.noa`、`system/yosuga.csx`。原版开场视频也在原目录读取；它和原有 MEI 播放器一样会把有上限的压缩媒体字节放进内存，不会在磁盘上生成第二份。仅提供网络流或缺少随机读取的文档提供程序可能不兼容，请选已解压到手机本地的目录。

存档仍写在应用私有存储，不会写进原作目录。旧安装留下的资源副本不会自动删除或继续当作当前来源，第一次更新到就地读取时要选一次原始目录。原包覆盖升级仍要求相同包名和签名；不要为了装独立测试包卸载已有版本。

## 构建 APK

先在 Urgal 仓库根目录运行 `python3 tools/prepare_entis.py`，然后 `cd apps/entis`。更新共享插件后重新准备，再导入或导出 Godot 项目。

安装匹配的 Godot **4.7** 与 Android 导出模板、Java SDK 和 Android SDK，并按 [Godot Android 导出说明](https://docs.godotengine.org/en/4.7/tutorials/export/exporting_for_android.html) 配置编辑器。原生 codec 构建固定 Android NDK r28b（`28.1.13356709`）和 CMake 3.18+：

```sh
cd godot_port
export YOSUGA_REFERENCE_ROOT="$HOME/.cache/urgal/entis-reference"
ANDROID_NDK_HOME="/path/to/android-ndk/28.1.13356709" ./tools/build_android_codec.sh
(cd android/libs/arm64-v8a && sha256sum --check SHA256SUMS)
godot --headless --path . --import
godot --headless --path . --export-debug "Android ARM64" /path/to/Entis-Android-arm64.apk
```

构建脚本可构建多种 ABI，发布预设只选择 `arm64-v8a`；所有 Android 解码使用 GDExtension 中的原生库，不执行 Linux helper。正式签名版本应配置自己的发行密钥并使用 `--export-release`，不要提交私钥或以 debug 签名替代发布签名。项目的公开导出预设排除了原版资源，即使桌面上已执行游戏资源暂存脚本也不应把暂存目录当 APK 交付源。

Android 默认保留系统导航，不启用隐藏系统栏的沉浸模式，避免设备把首次边缘滑动用于唤出系统栏。手游内的返回仍交给当前原版脚本，不模拟侧滑或创建替代菜单。相隔很近的重复系统回调只交付一次。

## 字体与缺字回退

正常启动仍直达原版主菜单。可在首次目录选择页打开「字体设置」，支持的 Android 启动器也会在长按应用图标时显示快捷入口。横屏主菜单有足够的画布外留白时会额外显示一个小小的「字体」按钮。快捷入口从剧情返回时不打断剧情，等回到主菜单再打开。

使用系统文件选择器给本地字体文件授权。可选择仅补缺字，或按指定原版字体族替换；TTC 还可选择字面。只记录只读授权和配置，不复制用户字体，不改原始脚本或存档。字体被删除、移动或撤销授权时退回正常字体；恢复默认也不修改外部字体文件。共享布局先尝试原字体及可用回退，仍缺的符号使用随包开放许可的备用字形，保留全角占位。

## 验收边界

`tests/android_import_smoke.gd` 在隔离目录验证路径与归档身份、记住并替换目录元数据、只读验证和拒绝无效选择。Linux 上运行该测试不代表 Android 提供程序授权已经通过。本版本仍需用该 APK 真机验证：

- 全新安装，取消与重试后选择原目录，看到原版主菜单且没有生成第二份资源；强制停止并重开，确认无需重选。撤销权限或移动目录后，应重新选择。
- 标题界面进入开场，确认原版媒体正常播放，再走到第一个真实剧情选择。
- 对话单次点按、设置与记录滑条拖动、层级返回键、两侧刘海与底部手势边界。
- 开场视频、BGM 和角色语音播放时切后台再返回，不跳段、不叠音；一次跨进程存档/恢复。
