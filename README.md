<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/freefall-logo-dark.png">
    <source media="(prefers-color-scheme: light)" srcset="assets/freefall-logo-light.png">
    <img src="assets/freefall-logo-light.png" alt="Freefall" width="320">
  </picture>
</p>

<p align="center"><b>用语音告诉电脑要做什么，Freefall 会看屏幕并代你操作。</b></p>

> **非官方中文社区版。** 本仓库由社区整理，方便中文用户了解和使用 Freefall，不代表上游作者发布或背书。已将首页说明、快速上手指南及 macOS 应用中的固定界面文案翻译为中文；命令行工具、部分诊断细节、macOS 自带系统界面以及模型生成的回答仍可能显示英文。上游英文 README 的原文副本见 [README.en.md](README.en.md)，来源与同步方法见 [UPSTREAM.md](UPSTREAM.md)。
>
> 当前整理同步至上游 `main` 分支提交 [`6557f210e3569c6496ae322391da630d515460d6`](https://github.com/walidboulanouar/freefall/commit/6557f210e3569c6496ae322391da630d515460d6)（2026-12-18），程序版本仍为 `0.3.0`。本仓库目前尚未发布独立的中文安装包；下载链接指向上游发布页。

## Freefall 是什么？

Freefall 是一个开源桌面助手。它可以读取屏幕画面和语音指令，让 AI 规划步骤，再通过鼠标、键盘和系统辅助功能操作电脑。它支持多种云端模型，也支持本地或自托管模型，并提供命令行和 MCP 接口，供其他 AI 编程助手调用。

常见用途包括：打开应用、搜索网页、填写表单、操作桌面软件，以及在屏幕上标出按钮并讲解操作步骤。实际效果取决于所选模型、应用界面和系统权限。

## 最近同步的上游改进

当前代码同步至上游 `main` 的 `6557f21`。这次更新包含：当一项任务连续三轮都被安全规则拦截、没有实际执行任何操作时，系统会提前停止；Rust 安全规则与 Python 规则的续行和类型判断保持一致。程序版本仍为 `0.3.0`，Windows 和 Linux 仍属预览版。

## 下载与安装

**macOS：**上游面向搭载 Apple 芯片、运行 macOS 14 或更高版本的 Mac 提供 DMG 和安装脚本。安装包、校验和及最新说明请查看[上游 Releases](https://github.com/walidboulanouar/freefall/releases)。首次打开如果被 macOS 拦截，请先阅读上游的安全提示；当前上游说明其应用尚未使用 Apple Developer ID 签名。

```bash
curl -fsSL https://walidboulanouar.github.io/freefall/install.sh | sh
```

这条命令会下载并运行上游安装脚本；上游说明脚本会在安装前校验 SHA-256。若你更愿意手动检查安装文件，可从 Releases 下载 DMG，并对照同一发布中的校验文件。

**从源码构建 macOS App：**需要 macOS Command Line Tools、Python 3.11+ 或 `uv`，不需要完整 Xcode。在本仓库根目录运行：

```bash
make app
open app/build/Freefall.app
```

从 0.3.0 开始，`make app` 默认使用稳定的本机签名，以便同一台 Mac 重建后沿用已授予的权限。请保留源码目录和 `.venv`，本地构建的应用会从这里启动脑端服务。

Windows（MSI）和 Linux（AppImage）目前属于预览版本，下载前请查看[上游发布说明](https://github.com/walidboulanouar/freefall/releases)。

## 第一次启动

1. 可先在设置向导中试用首次预演。它使用模拟画面，不读取真实屏幕、不需要模型密钥，也不会操作电脑。
2. 选择服务商和模型；使用云端模型时，粘贴对应的 API Key。Mac App 会把密钥保存在当前用户的登录钥匙串中。
3. 确认数据共享范围并授予所需权限后，先选 **Dry-run（预演）**：Freefall 会展示计划和目标位置，但不会点击或输入。
4. 确认计划符合预期后，再选择实际操作模式。敏感操作仍可能要求你确认。

没有 API Key 时，可以选 **Demo** 体验预演。它使用脚本化示例，不需要模型密钥，也不需要联网。

macOS 可能会请求以下权限：

| 权限 | 用途 |
|---|---|
| 屏幕录制 | 读取屏幕画面，以便模型判断当前界面 |
| 辅助功能 | 定位界面元素、点击按钮、聚焦输入框和输入文字 |
| 麦克风 | 使用按住说话功能 |
| 语音识别 | 需要使用 Apple 本机语音识别作为备用方案时申请 |
| 输入监控 | 只有系统不允许监听停止快捷键时才可能需要 |

## 四种操作模式

| 模式 | 行为 | 适合场景 |
|---|---|---|
| **Dry-run（预演）** | 规划并展示将要执行的操作，不发送鼠标或键盘输入 | 第一次试用、检查模型计划 |
| **Background（后台）** | 在目标应用中操作，尽量不移动你的鼠标；这是 Mac App 的默认模式 | 希望继续使用其他应用 |
| **Drive（接管）** | 使用真实鼠标和键盘操作；需要在设置中允许 | 需要依赖实际鼠标坐标的操作 |
| **Guide（指导）** | 语音讲解，并在界面上指示或标注位置，不会点击或输入 | 学习新软件、寻找菜单和按钮 |

**中文社区版快捷打开（macOS）**：用本仓库的应用和本机脑端，在默认后台模式下直接输入或按住快捷键说“打开网易云”，就会尝试显示网易云音乐的窗口，无需切到接管。想留在当前应用，改说“后台打开网易云”。[使用范围和常见问题](docs/zh-CN/quick-start.md#用中文打开应用)

任何模式下，一秒内连续按两次 **Esc** 都可以停止任务。Drive 和预演过程中，如果你移动鼠标或输入文字，当前任务会停止或让出控制权。

## 模型与中文语音

Freefall 支持 OpenAI、Anthropic、Google Gemini、OpenRouter、DeepSeek，以及 Ollama、LM Studio、vLLM 等本地或自托管服务；也可以通过已登录的 Codex CLI 使用 ChatGPT 方案。服务是否可用、费用和数据处理方式由你选择的服务商决定。

**自定义模型与 API 中转（中文社区版扩展）**：适用于使用 API 中转或自托管模型的用户。使用本仓库构建 macOS 应用和脑端后，前往 **设置 → 模型 → 添加自定义模型**，为每个服务建立独立配置：

- 支持 **OpenAI Chat Completions**、**OpenAI Responses** 和 **Anthropic Messages** 三种常用请求格式；按服务实际提供的接口格式选择，不要只按模型品牌判断。
- 填写配置名称、基础地址和 API Key。可点 **获取模型** 搜索并选择模型；如果服务没有提供模型列表接口，也可以手动填写模型 ID。
- 配置可保存并在 **服务商和模型** 菜单中切换。密钥保存在 macOS 登录钥匙串中；连接测试会发送合成图片和测试指令，不会截取当前屏幕或执行模型返回的操作。
- 此配置只用于任务规划，不会配置语音服务；远程中转地址须使用 HTTPS。上游官方安装包不包含这项社区扩展。

完整配置步骤、地址示例和排错说明见[中转配置和排错](docs/zh-CN/quick-start.md#自定义模型与-api-中转)。

中文语音识别可通过 `zh` 语言代码提示。若短语音识别语言不稳定，可以在 `~/.config/freefall/config.toml` 的顶层设置：

```toml
stt_language = "zh"
```

云端语音识别会把音频发送给相应服务商。本地语音识别可把音频留在这台电脑上，但识别出的请求文字仍会发送给你选择的规划模型；如果希望屏幕和请求都留在本机，需要同时使用本地模型。

## 隐私与安全

Freefall 的工作需要读取屏幕，并可能把画面、语音和当前应用的界面文字发送给你选择的模型服务商。默认模式会采集当前显示器上的窗口；**Private（隐私）模式**只共享你选定应用的窗口，其他区域会遮黑。密码框内容不会被读取或发送。

- 使用云端模型时，屏幕、语音或界面文字可能离开本机；可在设置中查看共享状态和目标服务商。
- 在本机运行的本地模型可以让模型处理留在本机；选择本地语音识别也可以让语音音频不上传。
- 上游说明不收集遥测；运行计时日志保存在本机。
- 发送消息、删除、付款和输入凭据等操作默认会请求确认。设置中可以关闭确认，建议保留。
- HTTP 版 MCP 默认只监听本机地址并要求 Bearer Token。不要把服务或令牌直接暴露给不可信网络。

详细说明见[中文快速上手与隐私说明](docs/zh-CN/quick-start.md)和上游的[数据离开电脑说明](https://github.com/walidboulanouar/freefall/tree/main/docs/what-leaves-your-computer)。

## 命令行与 MCP

源码安装后，`freefall` 命令可以检查环境、预演任务或连接其他 AI Agent。最安全的首次命令是离线 Demo：

```bash
make demo
make doctor
```

Freefall 还提供 MCP 服务，可供 Codex、Claude Code 和 Cursor 等客户端观察屏幕、启动任务、查询状态或发送操作。MCP 会获得操作电脑的能力，配置前请阅读[上游 MCP 说明](README.en.md#use-it-from-other-agents-mcp)，并只连接可信客户端。

## 版本、来源与许可

- 上游项目：[walidboulanouar/freefall](https://github.com/walidboulanouar/freefall)
- 本地中文说明基于上游提交：`8fc22dd0255aebf05d1aa777dd2920ebdcdd472a`
- 上游许可证：MIT；本仓库保留原始 [LICENSE](LICENSE)。
- 中文 README 和指南为本仓库新增的整理内容；本仓库的来源、同步规则和翻译范围记录在 [UPSTREAM.md](UPSTREAM.md)。
