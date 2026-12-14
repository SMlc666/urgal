# Urgal 通用数据补丁格式规范（v1 草案）

本文档提出 Urgal 通用纯数据补丁格式（`format_version = 1`，推荐扩展名 `.urgalpatch`，标准 ZIP 容器）。

本草案尚未冻结。合并前验证跨脚本调用的文本身份、ZIP 解包资源上限，以及 Android 真机导入、重启、停用和回退。

## 1. 安全与不变量原则
- **纯数据、零代码执行**：补丁包内禁止出现任何脚本、可执行文件或 Godot 资源场景（`.gd`、`.gdc`、`.gdextension`、`.so`、`.dll`、`.exe`、`.sh`、`.py`、`.apk`、`.pck`、`.tscn`、`.tres` 等），校验阶段直接拒绝。
- **零原版目录修改**：补丁永不写入原版游戏目录；导入时复制到应用私有沙盒（`user://urgal_patches/<engine_id>/<game_id>/packages/`），使用临时文件回读校验 + 原子 `rename` 提交。
- **先校验后启用、失败无副作用**：校验失败（版本不匹配、SHA-256 损坏、路径越界、冲突）时仅记录失败原因，不影响原版或上一个已启用的补丁。
- **显示层替换、逻辑不变**：文本汉化按稳定的 `(script_file / script_id, sidx)` 在显示层替换（如 Hy VM 的 `0x40` 对白与 `0x78` 选项），不修改原始脚本字节流，不拦截 `0x28` 字符串变量或 `0x30` 场景跳转，确保分支、语音 ID、既有存档与 `SRAuthoredRead-v1.dat` 已读键完全不变。

## 2. 目录结构与 `manifest.json`
```text
my_patch.urgalpatch (ZIP)
├── manifest.json
├── text/
│   └── scripts.json
└── assets/               (可选，只读 VFS 覆写资源，如位图菜单/曲名/片尾)
    └── ...
```

`manifest.json` 最小字段：
```json
{
  "format_version": 1,
  "patch_id": "sr-zh-hans-sample",
  "patch_version": "0.1.0",
  "title": "Symphonic Rain 简中补丁",
  "engine_id": "kogado_hy",
  "game_id": "symphonic_rain",
  "locale": "zh-Hans",
  "target_fingerprints": {
    "SR.exe": "<64-char lowercase sha256>",
    "Script.pak": "<64-char lowercase sha256>"
  },
  "text_tables": [
    {
      "path": "text/scripts.json",
      "sha256": "<64-char lowercase sha256>"
    }
  ],
  "asset_overrides": [
    {
      "virtual_path": "SR/ExampleAsset",
      "patch_path": "assets/ExampleAsset",
      "sha256": "<64-char lowercase sha256>"
    }
  ]
}
```

### 可选排版声明

在 `manifest.json` 顶层添加 `"text_layout": "unicode-cjk"` 可为 Hy 的 NovelWin 书信正文启用 Unicode 等宽排版。省略时沿用原生 CP932 双字节规则，不从语言、补丁名或是否启用补丁推断；未知值（包括空串、null 和非字符串）按 `INVALID_MANIFEST` 拒绝。仍使用格式版本 1。

仅命中译文表的 0x40 片段使用该规则；同一页内未翻译的原文、纯资源补丁、普通对话和选项不受影响。每个可打印码点占一格（20×24，包括拉丁字母和数字），换行显式指定；保留原版每行 25 格及特定尾标点第 26 格、最多 16 行的限制，不自动换行。请按此拆行并选用覆盖译文字形的字体；本声明不提供字体或复杂文字组合。读档沿用已保存页面的排版标记，旧存档无标记时按原版显示。

## 3. 文本映射表格式（`urgal-text-v1`）
```json
{
  "schema": "urgal-text-v1",
  "scripts": {
    "scr0001": {
      "script_sha256": "<可选：原版脚本字节 SHA-256>",
      "strings": {
        "1": "克里斯。现在，外面还在下雨吗？"
      }
    }
  },
  "by_script_id": {
    "1": {
      "script_sha256": "<可选>",
      "strings": {
        "1": "克里斯。现在，外面还在下雨吗？"
      }
    }
  }
}
```

## 4. 错误码契约
- `CORRUPT_ARCHIVE` / `INVALID_MANIFEST` / `UNSUPPORTED_FORMAT` / `INVALID_TEXT_TABLE`
- `EXECUTABLE_REJECTED`（检测到禁止后缀）
- `PATH_TRAVERSAL`（路径越界、绝对路径、反斜杠或符号链接）
- `HASH_MISMATCH`（条目 SHA-256 校验失败）
- `CONFLICT`（重复脚本条目、重复台词编号或重复虚拟资源路径）
- `ENGINE_MISMATCH` / `GAME_MISMATCH` / `VERSION_MISMATCH`（目标引擎、游戏或原版文件指纹不匹配）

Android 通过系统文件夹选择器获得的 SAF 树 URI 不是本地目录路径。导入、重启加载和回退均通过授权树逐项打开指纹文件，并校验实际 SHA-256；如果文件不可读或版本不匹配，不激活候选补丁。桌面普通路径仍先做目录存在性检查。

## 5. 验收记录（桌面/无素材与 Android 真机分开记录）
- **桌面 / 无素材自动化验证（`tests/test_urgal_patch_system.gd`）**：已覆盖合成日→简中端到端运行、分支/语音/存档/已读键不变性、停用恢复、版本不匹配、坏包、哈希篡改、路径越界、可执行文件拒绝、重复冲突、VFS 覆写卸载、重启持久化、单步回退、模拟 SAF 权限回收，以及 `HyBitmapFont` 简中字形与窄框断行/裁切检查。
- **Android 真机实测（待真机执行）**：系统文件选择器（SAF）实际导入 `.urgalpatch`、APK 安装运行、应用重启与系统权限回收后的真机实测结果须单独记录，不以桌面模拟替代。
