# Hy 输入、日历与音游：历史逆向笔记

这些是《交响乐之雨》同一原版发行样本的静态观察和移植回归入口；地址不是所有 Hy 游戏或其他发行版的 ABI。早期移植观察与当前实现有冲突时，以链接的代码和测试为准。除明确说明外，不是原版 Wine 或 Windows 的逐帧运行证据。

## Config：拖动捕获与 AutoSkipWait

- **原版静态证据：** 九条滑杆各绑定按下和移动，DFM 里的 8×8 是占位，不能反推运行时布局。THyRGBPanel 在 `4D87C2 → 4D7884` 获取捕获；`4D82E4` 优先把移动交给捕获者并换算坐标，`4D8857` 释放。BGM 与自动等待的移动处理仅在左键位 `0x08` 存在时沿用按下的值映射。由此能确认拖动跨过另一行时仍属原控件，不能据此确认每条轨道的绝对屏幕坐标。
- **移植验收：** [拖动回归](../tests/kogado_hy/test_hy_config_drag.gd) 覆盖九条滑杆、跨行捕获、释放/失焦与不误触返回。自动等待数值和计时见[证据总表](HY_ENGINE_EVIDENCE_DOSSIER.md#auto-reading-delay)与[回归](../tests/kogado_hy/test_hy_config_auto_delay.gd)；未证明原版物理帧时序。

## 选曲：正常、焦点、按下、禁用不是同一帧

- **原版静态证据：** `TSongSelectMenu` 的 Back/Next/Play 使用六帧：正常 0、焦点循环 1–3、按下 4、禁用 5；Exit 是正常 0、焦点 1、按下 2、禁用 3。焦点按 `AnimeWait=4` 推进，`4DC268` 把它循环回焦点首帧。按钮在左键捕获后、同控件内干净释放时才调用 OnClick（`4D889C–4D88D0`）。跨出后释放不会触发。
- **移植验收：** [选曲指针回归](../tests/kogado_hy/test_hy_song_select_pointer.gd) 区分按下、松手、取消和焦点动画。逻辑 tick 不等于原版实时时钟测量。

## Save/Load：行号、滚动条与有意保留的第 100 个槽位

- **原版静态证据：** 行号是滚动起点加行 Tag（`4445C9`），不是固定屏幕行号。轨道高 181、滑块高 90、行程 91；`4446B0` 将指针居中到滑块，原版顶部行范围 0–89（槽位 0–98），不是按页跳转。三个操作按钮以实际帧面积处理，DFM 的 8×8 不能当点击范围。
- **移植差异：** Urgal 保留自己已经支持的槽位 99，因此顶部行范围 0–90，保留同样的居中映射而不丢存档。见 [DFM 回归](../tests/test_hy_dfm_save_menu.gd) 与[滚动回归](../tests/test_hy_save_scrollbar.gd)。空 Load 槽位不成为有效选中；场景底图与空槽表现的门槛跟随 [#127](https://github.com/SMlc666/urgal/pull/127)。

## MenuWin：能打开菜单不等于每个按钮可用

- **原版静态证据：** `4352D4 / 4371A0` 按暂停阶段算可用操作。普通稳定点击等待（3）才是全开；脚本计时（2）或绘制/揭示让步（5）仅 Skip、Auto、Title、Exit；选择已就绪（8）禁 Skip/Auto；地图已就绪（11）只有 Save、Load、Config、Title、Exit。隐藏、Backlog 或系统对话框所处层级还会收紧条件。打开本身另经 `4372EC` 检查；不要把任意动画帧当成可开菜单。
- **移植验收：** [菜单策略](../tests/kogado_hy/test_hy_menu_policy.gd)、[地图菜单](../tests/test_hy_map_menu.gd)与[地图存读档](../tests/test_hy_map_save.gd)。关闭或取消子对话框不应再次提交地图选择；真正载入时按存档的等待类型恢复。自动化断言不代替原版的 Esc 时延测量。

## 剧情 Auto 指示灯：视觉节拍与对白等待分开

- **原版静态证据：** 独立 GameTimer 的累计步数经 `4168D2 → 41B5F8` 投递。每个正逻辑步单独经过面板遍历 `4D96EC`，可见按钮再走 `4DC184`。按钮的动画计数和脚本对白的等待量不是同一件事。
- **移植边界：** 只在连续、前台、正常倍速的 Godot 回调中，物理步确实达到上限且时差超过一整步时，给当前 Auto 图块补回有证据的整步。它不补共享时钟、不提前对白、不改 Skip、也不补画已过去的帧。暂停、失焦、菜单和隐藏中断连续性。固定版 Godot 的实际主线程停顿和原版资源的移植端图块验证均不代表原版窗口或 Android 到屏时序。

## 原版星期偏移，不能用宿主公历代替

- **原版静态证据：** `0x71 → 426970 → 405414 → 4052DC` 用一基月表和日字段计算星期；例如 11 月 28 日为 1，`at01_1` 才去工作日分支。旧移植直接套用宿主公历得到周日，走到脚本本来就有的空调用栈 RET；不是丢了下一场景或缺一层调用。不要改 RET/GOTO 来绕过日历误判。
- **移植验收：** [星期回归](../tests/kogado_hy/test_hy_weekday.gd) 和[原资源路线](../tests/test_hy_map_routes_live.gd)。实资源路线是移植版执行原脚本，不是原版执行轨迹。

## 剧情音游：回传人气槽，不回传分数或状态

- **原版静态证据：** `0x7C` 的实际表项是 `426C9C`（早期笔记的 `426C68` 属于 `0x7A`，不要照抄）。续跑原因 4 时 `4358BE` 把结果推回脚本栈；正常结算的值来自 `441C3C`，是 0–59 的最终人气槽。结果状态、Free Play 排名分数和脚本返回寄存器是不同东西；后者由后续脚本指令自行写入。
- **移植验收：** [结果回传回归](../tests/kogado_hy/test_hy_rhythm_result.gd)。这不证明头一键的真实音频判定、退出按键时机或联网排行。

## Settled room rendering cost

The Type 5 window effect adds `alpha >> 3` to each masked pixel. Areas
outside the precomputed alpha support therefore cannot change the frame.
Clip only that scan in the live masked room pass. Keep mask identity,
random state, per-tick simulation, unmasked weather, and retained outgoing
weather independent.

During a settled ordinary dialogue, the frame art is blended over the
already painted backdrop. A repeated, eligible full-frame-art region
can reuse the previous blend only if the source art and the backdrop
region match byte for byte, including alpha. Retain the normal
compositor for partial/clipped, animated, and non-settled draws. Do not
reuse buttons, text, or the page indicator through this cache.

On a generated 640×480 room at 60 host deliveries per second, the sparse
window raster's Linux CPU median fell from 0.65 to 0.16 ms; that change
alone reduced full software composition from 7.11 to 6.44 ms. For the
independent frame cache, a predominantly transparent rim control fell by
roughly 0.6–0.8 ms in full CPU composition. The dense rain control had no
repeatable gain. The paired runs matched the entire RGBA sequence, frame
submission indices, and random-state progression. These are generated
desktop CPU measurements, not Android FPS, a GPU upload benchmark, or
evidence about the first glyph after tapping to continue.
