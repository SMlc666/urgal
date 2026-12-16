# 逆向证据与兼容性文档

Urgal 的逆向结论以本仓库为准。改动原版兼容行为的 PR，应在同一变更里更新这里链接的文档，或在 PR 说明中指向仍然适用的证据；不要只留在聊天、Issue 评论或本地笔记里。

## 从哪里开始

- [Hy 核心与作品层的证据总表](HY_ENGINE_EVIDENCE_DOSSIER.md)：引擎边界、VM、存档、菜单与音频。
- [Hy 输入、日历与音游：历史逆向笔记](HY_RUNTIME_RESEARCH_NOTES.md)：Config、选曲、Save/Load、MenuWin、星期计算与剧情音游的原版契约。
- [Hy 消息时序](HY_MESSAGE_TIMING_EVIDENCE.md) · [对话框裁剪](HY_MESWIN_MANUAL_CROP.md) · [人物横向坐标](HY_ACTOR_HORIZONTAL_GEOMETRY.md) · [系统 UI 音效](HY_SYSTEM_UI_SOUND_EVIDENCE.md) · [已读记录](hy-authored-read.md)。
- [Hy 剧情逻辑时钟](HY_SCRIPT_CALENDAR.md)：原版 TEXT/TIMER 累计、场景上限与存档字段。
- [Hy 开场影片与剧情交接](../tools/sr_runtime_observer/OPENING_MOVIE_FRONTIER.md)：原版电影阶段的归属、回到剧情的检查点和结束原因。
- [Hy 转场内的窗雨双层](HY_WEATHER_STAGE_BANKS.md)：原版 WeatherBack 切换、更新条件和离屏验证边界。
- [Hy 合成动画覆盖](HY_SYNTHETIC_MOTION_COVERAGE.md) · [双端检查点对照方法](checkpoint-comparison.md)：验证能证明什么，哪些路径还没跑到。
- [Hy Musicu 歌词画质](HY_MUSICU_LYRIC_QUALITY.md)：原版的双倍字形、字影合成和三档验证。
- [Hy Musicu 音游上半屏](HY_MUSICU_BACKDROP_EVIDENCE.md)：角色图层、动作脚本、开关与背景转场的原版证据。
- [Entis 宿主行为](entis-hosted-player.md) · [Entis 迁移记录](entis_gls_migration_guide.md)。

## 新证据怎么入库

1. 写明对象和版本。可记录发行版、公开提交、可复核的资源指纹或地址，不把另一个版本的地址当通用契约。
2. 分开写**原版观察、移植实现、验收边界**。明确证据来自静态逆向、原版实际运行、移植版加原版资源，还是无素材合成测试；没有跑的记为未验证。附对应代码、测试入口和已知反例。
3. 在引擎文档里就地维护；只有独立主题才另建页面并更新本索引。历史笔记如有纠正，留一行说明，不用旧分析覆盖已经确认的结果。
4. 公开仓库只提交自己整理的行为描述、测量摘要与合成复现。原版二进制、资源、整份反编译输出、私人截图、存档和访问链接不入库。
