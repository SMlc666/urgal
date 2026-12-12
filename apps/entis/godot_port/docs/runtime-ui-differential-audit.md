# 原版界面对照审计：起点与验证矩阵

## 固定基线

- 移植基线：`3e6e27d45b7d42c6d542382b1386d8d2129365a4`（第五轮交付，不是 main）。
- 使用本地持有的同一版原始游戏。Windows 对照开始前，记下 EXE、`system/yosuga.csx`、界面 NOA 的 SHA-256 和实际分辨率，按同一个初始设置从新档启动。储存目录隔离，原件不动。
- 原版实跑、原版静态脚本/素材、移植实跑是三类不同证据。原版脚本在 Godot 上执行不是 Windows 原版实跑。无窗口环境不能用于判断掉帧或足量像素等价。

## 第一刀：只拆视觉适配，不改规则

`native_text_style.gd` 把原版文本描述投影成 Godot `Label/RichTextLabel` 主题，覆盖姓名、对白、HostSprite 文本三处。它不参与 VM 指令、控件的输入、离场或持久化。测试覆盖两类标签、字体/阴影/透明度/行间距和复用时旧状态清理。

后续优先拆这两层，不混在一个行为变更里：

1. **呈现层**：独立按钮状态选图、焦点高亮、输入可用性投影；由上游传入资格，不另实现模态决定。对单独 hover 的图像辨识正确后再修改选图策略。
2. **事件桥**：将 Godot 信号翻译为 Host 命令，保留发送前和出队时的归属检查，不更改 HostWindow 队列语义。视窗焦点、脚本焦点和鼠标悬停是不同变量。

逻辑和证据优先放在分层边界：视窗收到什么输入 → 哪个窗口/控件拥有它 → CSX 消费什么 → 投影显示了什么。行为修复单独提交。

## 复现方式

先构建 Linux codec，准备原始素材只读目录和与仓库、素材、临时目录都不重叠的磁盘运行目录，然后：

```sh
GODOT_BIN=/path/to/pinned-godot \
Y2K_RUN_PARENT=/path/to/disk-run-parent \
Y2K_KEEP_TEST_ARTIFACTS=1 \
bash godot_port/tests/run_native_real_resource_smokes.sh --ui-matrix /path/to/original
```

`native_modal_focus.log` 的 `UI_AUDIT` 行是版本为 1 的 JSON 检查点。默认在一轮真实 Title 会话中检查标题设置/读档退出，再点原版开始键进入 Story，经过 Story 设置、个别设定、History/Save 和确认返回 Title。记录脚本模态栈、原始控件 ID、焦点、投影交互状态和该检查点的队列快照。不记录进程内对象 ID、存档或对话内容。队列是检查点快照，不是逐事件消费日志；运行日志不等于像素录像。单独诊断可向测试传 `--title-only` 或 `--story-only`。

## 同步对照项目

| 路径 | 比什么 | 结论门槛 |
| --- | --- | --- |
| Title → 开始 → Story → 设置 → 个别设定 | 命令进入的顺序；父滑条与音量开关是否可交互；点击前后值 | 同一次会话；只比较到达相同窗口和对话标记时的状态 |
| 个别设定 → 退场 → 父设置 → Story | 分别尝试 Q、Esc、右键；父层何时恢复；遮罩与透明角 | 区分原版绑定和移植快捷键；原版行为不能由移植 PASS 推断 |
| 音量按钮：平常 → hover → 按下 → 移开 | 固定相同勾选和焦点状态；比较波纹的小范围 RGBA、选图和设置提交事件 | 区分原版资源状态帧、Godot 选图、高亮叠加、逻辑值改变 |
| 开/关动效 | 记录首帧、最后一帧、输入恢复时刻及帧间隔；固定渲染条件并多循环取样 | authored duration、移植投影耗时、真实桌面帧间隔是不同指标，headless 只能支持前两类局部证据 |

**首个已定位的素材差异：** 原表单 `system/frame.noa:system.inf` 中，设置 `ID_CHECK_VOICE` 与个别设定 `ID_SORA` 都引用 `ID_BTN_CONFIG_SOUND_ON`（`FRM_0217.eri`）。同一行中，宽高均为 37×27，普通、焦点、已选、已选焦点的 x 分别为 0、37、74、111。当前移植选中时 hover 仍沿用 x=74 的图；原素材另有 `pushed_focus`，但原版运行时何时选它还没有录像证据。下一次可以直接锁定这两个按钮，先分别比对已选和未选的四种画面，再改状态选择规则，不必猜是事件失效还是选图缺失。

原资源 `input.xml` 中的 Q 映射到 `button:5`，原始 CSX 的 `ConfigWindow::voiceDetails` 轮询 `GetJoyButtonPushed(5)`。第五轮移植用 Esc/右键向当前模态注入相同的逻辑编号。**这是移植桥接，不能据此说原版 Esc/右键一定生效。** 原版键盘及处理帧顺序还需桌面实跑。

### 原脚本定位记录

以下偏移针对 SHA-256 为 `157be9eb39cdc2d3cb654096340ca686f4ef48ac7fd7a6255673ba5f0c79afb6` 的原始 CSX，来自静态解码：

- `ConfigWindow::voiceDetails`：退场分支调用淡出再分离精灵，期间没有观察到 `WaitUntilSpriteActive`。移植延迟移除只对这个已观察到的形状启用，它不是官方二进制时序的证明。
- `ConfigWindow::hide` `0x37425–0x37487`、`HistoryWindow::hide` `0x3ADF3–0x3AE55`、`LoadSaveWindow::hide` `0x32800–0x3285B`：可见 300ms 动画及条件等待；`Confirm` `0x3D4F7–0x3D54C` 也存在等待。不要把条件路径改写成所有关闭都等待。

存档格式、SDK 构建、全项目行为改写不在本次拆分范围内。
