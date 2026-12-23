# 上游来源与同步说明

## 项目来源

- 上游仓库：[walidboulanouar/freefall](https://github.com/walidboulanouar/freefall)
- 上游默认分支：`main`
- 当前本地来源提交：`ac5e2a1583e22b1880f7be0a0b0fdbf754558fe0`（2026-12-23）
- 当前上游程序版本：`0.3.0`
- 中文版已发布版本：`v0.3.1`（上游基线 `6557f21`）。当前源码仍沿用 `0.3.1` 版本号，本次同步尚未发包。
- 上游许可证：MIT，见本仓库保留的 [`LICENSE`](LICENSE)
- 上游英文 README 原文副本：[`README.en.md`](README.en.md)

本仓库是非官方中文社区整理版。中文化内容包括默认中文 README、中文快速上手指南，以及 macOS 应用中的固定界面文案（首次设置、设置、菜单栏弹窗、任务历史、屏幕浮层、快捷键、语音和更新提示等）。翻译只改用户可见的文字，协议字段、状态值、命令、参数、服务商与模型标识保持上游原样。命令行帮助和部分诊断输出、macOS 自带界面、第三方服务报错及模型生成内容可能仍为英文。`README.en.md` 是当前来源提交中的上游 README 副本，后续同步时需更新并保留来源记录。

## 社区功能扩展

自定义规划模型与 API 中转是本仓库新增的功能，不是上游原版的界面功能。macOS 端以 `CustomModel`、`CustomModelSettings`、`CustomModelView`、`CustomModelCatalog` 和 `CustomModelProbe` 管理配置、模型列表和连接测试；脑端由 `src/freefall/providers/custom.py` 复用上游三种流式适配器。合并上游时请保留 `custom:` 的独立密钥与地址、接收方确认和本机启动限制；如果上游调整模型接口，重点回归 `tests/test_custom_provider.py` 和 Swift 的 `CustomModel` 相关测试。应用和脑端需一起更新。

#### 统一任务验证层

- `server/task_verifier.py` 定义与应用无关的任务验证接口和 `ActionEvidence`。它只处理“动作已经收到确认后，如何等待新画面、暂存完成声明、读取独立证据”的生命周期，不包含网易云或其他应用名称。
- `server/task_plugins.py` 是可选验证器注册表。`session.py` 只负责为用户任务配置插件，`dispatch.py` 只调用统一接口；新增应用时应新增一个插件并注册匹配条件，不应再向通用脑循环添加 `if app == ...` 分支，也不应绕过安全门、客户端回执或屏幕捕获。
- 当前网易云逻辑仍在 `server/zh_completion.py`，但通过该接口接入。未来的浏览器、邮件或播放器适配器应复用 `ActionEvidence`，把“识别任务、状态读取、完成核验”放在插件内，并为每种状态写离线模拟测试。普通任务没有匹配插件时保持上游行为。

#### 自定义 Responses 错误处理

- `providers/openai_responses.py` 的 `_http_error`、`_event_error` 保留官方适配器的行为。只有 `providers/custom.py` 的 `CustomResponses` 覆盖这两个入口，用 `providers/custom_errors.py` 将 HTTP 或流内错误映射到固定提示和已知错误码。不要把中转返回的原文、请求内容或任意代码写入日志、历史或弹窗。`CustomModelProbe` 负责合成图连接测试的提示，`ChineseTaskNotice` 兼容只留有 `OpenAI Responses: error` 的旧记录。
- `server/session.py`、`server/dispatch.py` 只允许已协商中文客户端能力、用户直接发起的自定义接管任务在明确临时故障且本轮无文字、无操作、未持有输入时，消耗一个剩余轮次重新规划，每任务最多一次。不得重放操作、切换服务商或放宽安全检查。`server/zh_completion.py` 的只读曲目核验、连接测试、限流、拒绝或未知故障均不重试。
- 同步时回归 `tests/test_model_errors.py`、`tests/test_openai_adapters.py`、`tests/test_custom_provider.py` 和 Swift 的 `ChineseTaskNoticeTests`、`BrainProcessTests`。重点检查脱敏、首段输出标记、停止条件以及已确认操作不会被重放。

### 中文快捷打开（macOS 社区扩展）

这是可选扩展，不是对上游 `open` 语义的全局修改。只在客户端与本机脑端配套时启用。若合并上游时接口不再兼容，可先停用 `AppState.openSession` 中的 `enableDirectAppOpen()` 调用；客户端不再声明 `cn.app-open`，脑端即使用上游匹配结果。不要通过改写后台模式、关闭风控或调高重复次数来适配。

- **识别**：`src/freefall/server/zh_app_open.py` 集中维护用语、别名和适用范围。`session.py` 在原即时指令匹配后调用 `refine`，只把明确的用户启动意图放进本次运行的执行器。原任务标题不变。不从任务标题猜测是否允许切换前台。
- **传输**：`server/dispatch.py` 给这一次匹配的 `open` 附带可选 `cn_app_open` 字段，Swift 的 `WireCommand` 在 `Protocol.swift` 读取。没有这个字段时按上游原样执行。没有新增模型可写的指令、模式或持久化配置。合并时检查能力声明、单次命令投递、执行回执和取消机制。
- **执行**：`FreefallClient/DirectAppOpen.swift` 复用系统的应用名匹配和上游 `Executor`，只针对本次启动请求处理前台显示、最小化恢复和窗口验证。`ClientSession.swift` 保留停止检查；等待窗口时不占用串行输入队列。未改安全规则和上游 `Executor.swift`。
- **网易云播放**：仅配套客户端声明 `cn.netease-play` 且用户直接在接管模式下明确请求打开并播放时启用。`show-for-playback` 打开与 `PlayMenu` 播放分别经过安全检查并等待回执。`NetEasePlayback.swift` 仅在刚验证的网易云音乐进程仍在前台时操作“控制 → 播放”，通过菜单状态确认播放。`cn.netease.play` 不进入模型指令语法。未协商该能力、指定曲目或附带其他操作时保留原流程。
- **后续暂停与继续**：需额外协商 `cn.netease-control`。`MusicControl` 和 `NetEaseAction` 仅针对已运行的唯一网易云音乐进程，不重开应用、不使用坐标或媒体键。未点名时只接受前台播放器，或 Freefall 输入框与最近一次验证通过的进程（本次会话连续指令、10 分钟内）。一次控制只发送一个菜单操作，`observed.playback` 必须与目标状态一致。合并时注意 `Listening` 会清理上一轮输入，应保留已确认的播放器身份，但不能延长单次打开凭据；主动停止、换会话要清理。回归输入和语音的“打开并播放 → 暂停 → 暂停 → 继续播放”，以及目标变化、错误回执与旧客户端行为。
- **多步任务**：`session.py` 对用户直接发起的规划任务调用 `zh_app_open.configure_planner`。仅在配套 macOS 客户端、全屏幕共享、接管模式和 `custom:` 规划模型下启用 `BrainConfig.observe_after_open`。`brain/loop.py` 默认关闭此选项。启用时，若本轮首条有效指令以名称打开应用或文件夹，且没有按住的输入，就在这一条后结束本轮生成，保留安全检查、执行回执及原有画面等待，再由模型处理剩余任务。后续合并应检查同一批和跨批的指令都不会继续操作旧画面；不能把打开成功当成整项任务成功。原有跨轮防重复和任务时限不变。
- **选歌与完成核验**：同一范围内的用户直接请求由 `server/zh_completion.py` 识别，`session.py` 在规划前配置、失败时传递原因。`SessionBrain` 在 `server/dispatch.py` 暂存待核实的 `done`，只记录通过安全检查且执行成功的真实动作。明确报告未完成的操作不能靠本地判定的默认分值通过。仅对已协商 `cn.netease-status` 的网易云单曲选择请求（已喜欢、粤语或两者）关闭提前完成；保留上游安全门、重复保护、时限及最终验证。`Protocol.swift` 的 `ax.query/ax.result` 使用同名可选字段 `cn_netease_status`，`ClientSession` 只读前台网易云音乐的菜单，不获取曲库。调用一次原自定义模型对照本任务已经共享的前后画面，结果仅按 JSON 读取，绝不解析成命令。合并时回归 `tests/test_custom_provider.py` 的三种协议、无操作、旧画面、暂停、歌手/语种/收藏不符、复核中切走和无法读取状态等场景；`HistoryViewTests` 覆盖旧误报的展示，不改写历史文件。
- **选曲后的操作限制**：`zh_completion.py` 也识别“一首我喜欢的粤语”等省略说法。`SessionBrain._turn` 在收到双击成功回执、画面更新后先查本机播放状态；`_dispatch` 拦截同一批或后续回合的重复双击、右键与未核验的切歌操作。只有菜单复查仍为暂停、画面有效且未见播放证据时才允许一次单击纠正，仍走上游审批和目标检查。不能阻断停止和释放按键。合并时用 `tests/test_custom_provider.py` 验证原 10 轮点击序列、语义省略、断开或暂停中途变播放，不能放宽全局轮数或时限。
- **菜单延迟**：`zh_completion.py` 在选曲后等待播放栏更新。`say` 或 `done` 使用的暂停读数可能已过时，复查发现播放已开始时仅在剩余轮次内刷新一次，不得继续点击。`server/zh_playback.py` 在本机检查已有画面中的红色圆形暂停按钮及两侧切歌键，不另抓屏、不上传裁剪图。仅当前台网易云菜单可读、双击已确认、曲目复核前后两帧均有暂停按钮且独立曲目核验通过时，才能用画面补充滞后的菜单；不能仅凭图标判成功或让客户端直接提交视觉结论。`ChineseTaskNotice` 只调整旧提示的显示，不改历史结果。
- **提示**：`FreefallCore/ChineseTaskNotice.swift` 只转换已知诊断，包括单轮和多轮上限；`CompanionNotice`、`PopoverView`、`HistoryView` 和 `AppState` 负责显示。旧历史文件无须迁移。`CompanionSettings.load` 中未保存的语音快捷键会根据系统冲突重新计算，已明确选择的按键不反复改写。

合并后建议运行（仓库根目录，使用本地开发环境）：

```sh
.venv/bin/python -m pytest tests/test_zh_app_open.py tests/test_zh_music_play.py tests/test_instant*.py tests/test_server.py tests/test_custom_provider.py tests/test_planner_repeats.py tests/test_stream_repeats.py
app/scripts/test.sh --filter 'DirectAppOpen|NetEasePlayback|HistoryView|ChineseTaskNotice|CompanionNotice|SystemShortcuts'
```

网易云音乐已运行时可另行执行 `FREEFALL_CN_MUSIC_READONLY=1 app/scripts/test.sh --filter installedMenuReadOnly`，只检查当前版本的播放菜单是否可识别，不触发播放。

已有本仓库的 `app/build/FixtureApp.app` 时，可另行运行 `FREEFALL_CN_OPEN_TEST=1 app/scripts/test.sh --filter fixtureBackgroundThenShow`。这是显式开启的桌面测试，会先后台启动测试应用，再切到它的窗口；只传合成灰色画面，不使用真实模型密钥。测试前请先退出已有的 FixtureApp。发布前还应回归不支持该扩展的老客户端、预演和隐私模式。

## 本地 Git 远程

中文版社区仓库位于可公开访问的账号 [`zmh928/freefall-cn`](https://github.com/zmh928/freefall-cn)。维护者本地克隆使用 `origin` 指向中文社区仓库、`upstream` 指向上游官方仓库，并将 `main` 的推送目标设为 `origin`：

```text
origin   https://github.com/zmh928/freefall-cn.git
upstream https://github.com/walidboulanouar/freefall.git
```

新克隆中文社区仓库时，`origin` 通常已经指向中文社区仓库；如需添加上游，再运行：

```bash
git remote add upstream https://github.com/walidboulanouar/freefall.git
```

## 跟进上游更新

在中文仓库的 `main` 分支上确认工作区干净，先建立备份分支，再同步上游：

```bash
git fetch --no-tags upstream
git ls-remote --tags upstream
git log --oneline --left-right HEAD...upstream/main
git branch "backup/cn-before-$(git rev-parse --short HEAD)"
git merge --no-commit --no-ff -X theirs upstream/main
```

上游与中文版独立发版，可能使用同名标签。只查看上游标签，不覆盖本地中文版发行标签。

`-X theirs` 对冲突片段优先采用上游版本，不会整份覆盖未冲突的中文改动。自动合并后仍须检查剩余冲突以及能否正常构建。安全逻辑、权限、协议和启动流程以上游为准；在新版流程上恢复兼容的中文界面和社区扩展，并回归测试旧配置、模型选择和密钥传递。特别检查 `ClientSession` 的快捷打开和普通执行路径互斥，普通指令和元素指令均传递上游的 `confirmed` 标志。

如果上游修改了 `README.md`，合并时保留中文首页，并从新上游提交更新英文原文副本：

```bash
git show upstream/main:README.md > README.en.md
```

随后根据上游 README 和代码变化更新 `README.md`、`docs/zh-CN/quick-start.md` 中受影响的中文说明。检查所有下载链接、版本号、权限说明、模型能力和安全描述，确认测试通过后再用 `git add` 和 `git commit` 完成合并。

每次同步后，更新本文件中的来源提交、日期和程序版本；在中文 README 顶部同步更新来源信息。建议每次上游发布或涉及安装、安全、权限的重大变化时做一次同步检查。

## 版权与署名

- 保留上游 `LICENSE` 文件及其中的版权和许可声明，不替换为中文翻译版。
- 在中文首页明确标注上游项目地址、上游版本或提交，并说明本仓库是非官方中文社区整理版。
- `README.en.md` 用于保留来源文本；中文文档属于本仓库新增的翻译与整理内容，并沿用仓库根目录的 MIT 许可。具体文件可记录译者和更新日期。
- 不将中文整理版描述为上游官方发行，也不暗示上游作者为本仓库背书。
- 分发安装包前，另外核对二进制、依赖、模型和素材各自的许可与来源；上游 MIT 许可不代表第三方组件自动采用相同许可。
