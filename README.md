<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/freefall-logo-dark.png">
    <source media="(prefers-color-scheme: light)" srcset="assets/freefall-logo-light.png">
    <img src="assets/freefall-logo-light.png" alt="Freefall 标志" width="300">
  </picture>
</p>

<p align="center">
  <strong>把目标说出来，让 AI 看懂屏幕，并帮你操作电脑。</strong><br>
  不只是回答问题：Freefall 会观察当前界面、规划步骤、执行动作，并尽可能核验结果。
</p>

<p align="center">
  <a href="https://github.com/walidboulanouar/freefall">上游项目</a> ·
  <a href="https://github.com/zmh928/freefall-cn/releases">中文版发行包（v0.3.1）</a> ·
  <a href="docs/zh-CN/quick-start.md">中文快速上手</a> ·
  <a href="README.en.md">上游英文说明</a>
</p>

> **非官方中文社区版**：本仓库由社区维护，与上游作者及其组织无隶属或背书关系。我们在保留上游来源和 MIT 许可的基础上，提供中文说明、应用固定界面汉化，以及面向 API 中转用户的自定义模型配置。上游版本与同步记录见 [UPSTREAM.md](UPSTREAM.md)。
>
> **源码与发行包**：当前源码已同步上游 [`ac5e2a1`](https://github.com/walidboulanouar/freefall/commit/ac5e2a1583e22b1880f7be0a0b0fdbf754558fe0)（2026-12-23）。已发布的中文版 **v0.3.1** 不包含本次同步的敏感操作确认、重复发送保护和本地语音下载修复。体验这些改动需[从源码构建](#五分钟上手)。

---

## 这是什么？

Freefall 是一个开源桌面助手：你用语音或文字描述目标，它读取屏幕画面，由 AI 规划操作，再通过鼠标和键盘执行。它既可以独立使用，也能通过命令行和 MCP 接入 Codex、Claude Code、Cursor 等 AI 助手。

**一句话看懂工作流：**

**描述目标 → 观察屏幕 → 规划步骤 → 安全检查 → 执行并核验**

它适合打开应用、网页检索、填写表单、操作桌面软件，以及在屏幕上标注控件并讲解操作。执行效果取决于模型能力、应用界面和系统权限；涉及发送、删除、付款或输入凭据等敏感操作时，应先确认。

## 核心能力

| 能力 | 说明 |
|---|---|
| **看见屏幕，也能动手** | 结合屏幕画面与语音/文字任务，在桌面应用中执行鼠标和键盘操作。 |
| **从简单指令快速开始** | 能识别的滚动、切换标签页、缩放、输入等常见命令可走快速路径；复杂任务交给所选模型规划。 |
| **模型不绑定一家** | 支持 OpenAI、Anthropic、Google Gemini、OpenRouter，以及本地或自托管模型；还可添加兼容常见协议的中转服务。 |
| **先预演，再执行** | 提供 Dry-run、Background、Drive、Guide 多种模式；可以检查计划、保留人工控制，并在需要时停止。 |
| **可单独使用，也能被调用** | 除 macOS 应用外，还提供命令行和 MCP 接口，便于接入 Codex、Claude Code、Cursor 等工具。 |

**Live 实时语音模式仍属预览功能**，需要兼容的实时语音模型；启用前请查看当前模式的数据共享说明。

## 为什么看中文版？

| 重点 | 你能得到什么 |
|---|---|
| **不止文档汉化** | README、快速上手指南和 macOS 应用中的固定界面文案提供中文；命令行、系统弹窗、第三方服务错误及模型生成内容仍可能是英文。 |
| **中转配置更直接** | 可添加自己的模型服务地址与密钥，兼容 OpenAI Chat Completions、OpenAI Responses、Anthropic Messages 三种常见请求格式。 |
| **模型列表可自动获取** | 服务端提供模型列表时可直接获取；未提供时仍可手动填入模型 ID。配置可以保存、切换和单独测试。 |
| **方便跟进上游** | 保留上游仓库和提交记录，尽量把中文化及社区扩展与上游改动分开，降低后续同步成本。 |
| **独立发行，而非借用上游包** | 中文版安装包从本仓库对应版本的源码构建，随包提供校验和。 |

## 下载与发行包

> **中文版 v0.3.1 已发布。** 从本仓库 [Releases](https://github.com/zmh928/freefall-cn/releases/tag/v0.3.1) 下载独立安装包，安装前请用同一版本的 `SHA256SUMS` 核对文件。若需要官方原版，请从[上游发布页](https://github.com/walidboulanouar/freefall/releases)下载；两个项目的安装包和校验文件不能混用。
>
> 官方原版的其他下载渠道见[上游安装说明](README.en.md#install)。发现冒充官方的下载页面，请向[上游反馈](https://github.com/walidboulanouar/freefall/issues)。

| 平台 | 发行格式 | 支持情况 |
|---|---|---|
| macOS 14+（Apple 芯片） | DMG | 已提供；当前为未公证的临时签名包，首次打开可能需要按说明通过 macOS 安全提示。 |
| Windows x64 | MSI | 预览版；仍需更多真实设备测试。 |
| Linux x86_64 | AppImage | 预览版；支持范围和依赖以对应版本说明为准。 |

本仓库保留上游的多平台发布工作流。打新版本标签后，它会分别构建 macOS DMG、Windows MSI 和 Linux AppImage，并生成 `SHA256SUMS`、SBOM 与构建来源证明；Release 先进入草稿，检查文件和说明后再公开。**中文发行包不会复用上游 Release 的二进制。**

macOS 包由 Apple 芯片 Mac 构建。未配置 Developer ID 和公证凭据时，包会采用临时签名且不会公证；首次打开时 macOS 可能显示安全拦截提示。签名状态会在每次发行说明中明确标注，不会把未公证包装成已认证版本。

中文版的应用内自动更新尚未启用；发布新版本后，请从本仓库 Releases 手动下载并核对校验和。

## 五分钟上手

1. 从本仓库 [Releases](https://github.com/zmh928/freefall-cn/releases/tag/v0.3.1) 下载适用于你系统的中文版安装包。
2. 首次启动先体验 **Demo**：使用模拟步骤，不需要 API Key，也不读取真实屏幕。
3. 在设置中选择模型服务并配置密钥。中转服务请使用其实际支持的请求格式和 HTTPS 地址。
4. 先用 **Dry-run（预演）**检查模型准备执行的动作；确认无误后再切换到实际操作模式。
5. 授予应用所需的屏幕录制、辅助功能或麦克风权限。每项权限都有对应用途，可在系统设置中随时撤销。

从源码构建 macOS 应用（需要 Apple 芯片 Mac、macOS 14+、Command Line Tools 与 Python 3.11+）：

```bash
make app
open app/build/Freefall.app
```

## 中转用户：添加自定义模型

在 macOS 应用中打开 **设置 → 模型 → 添加自定义模型**，填写配置名称、API 基础地址、请求格式和 API Key。选择 **获取模型**尝试读取服务端模型列表；如果服务不提供列表接口，可手动输入模型 ID。保存后能在模型菜单中切换，并可单独测试连接。

- 支持 **OpenAI Chat Completions**、**OpenAI Responses**、**Anthropic Messages**。请按中转服务真正实现的协议选择，不要只看它宣传的模型品牌。
- 每份配置的地址、协议、模型和密钥独立保存；密钥由 macOS 登录钥匙串保管。
- 连接测试使用合成内容，不会上传当前屏幕截图，也不会执行模型返回的操作。
- 自定义模型用于任务规划；语音识别仍需单独选择语音服务。远程中转地址应使用 HTTPS。

配置示例、常见地址写法和排错步骤见[中文快速上手：自定义模型与 API 中转](docs/zh-CN/quick-start.md#自定义模型与-api-中转)。

## 四种操作模式

| 模式 | 行为 | 建议用途 |
|---|---|---|
| **Dry-run（预演）** | 展示规划结果，不发送鼠标或键盘动作 | 初次使用、检查模型计划 |
| **Background（后台）** | 在目标应用中操作，尽量不抢占鼠标 | 希望同时使用电脑上的其他应用 |
| **Drive（接管）** | 由 Freefall 使用实际鼠标和键盘 | 需要处理不易通过后台操作的界面 |
| **Guide（讲解）** | 标注界面元素并解释下一步，由你决定是否执行 | 学习操作流程、保留人工控制 |

先预演、再执行；无论选择哪种模式，都要留意屏幕当前状态。按下停止快捷键或主动接管输入，可中断正在进行的操作。

## 安全与隐私

Freefall 需要观察屏幕才能操作。使用云端模型时，屏幕画面、语音或当前应用中的文字可能发送给你选定的服务商；具体共享范围会受模式和设置影响。请只配置你信任的服务，并避免在任务中打开不应上传的内容。

- **Demo 不读取真实屏幕。** 真正执行前先使用 Dry-run 检查计划。
- **Private（隐私）模式**可限制共享到选定应用；其他屏幕区域会遮黑。密码框内容不会被读取或发送。
- **敏感动作需要确认。** 建议保留确认机制。当前源码中，即使关闭常规确认，识别到输入凭据、签名、付款或重复发送时仍会要求确认。已发布的 v0.3.1 不具备这次新增的保护。
- **本地模型与本地语音识别**可减少相应数据外传，但语音转写出的任务文字仍会交给你选择的规划模型。
- **MCP 是操作接口。** 它可以读取屏幕并控制电脑，只连接可信客户端；不要把服务端口或访问令牌暴露给不可信网络。

更完整的共享范围和权限说明见[中文快速上手指南](docs/zh-CN/quick-start.md)及上游[数据离开电脑说明](https://github.com/walidboulanouar/freefall/tree/main/docs/what-leaves-your-computer)。

## 命令行与 MCP

源码安装后，可用以下命令检查环境并体验离线演示：

```bash
make demo
make doctor
```

Freefall 还提供 MCP 服务，可让 Codex、Claude Code、Cursor 等客户端观察屏幕、启动任务、查询状态或发送操作。接入前请先阅读上游 [MCP 文档](README.en.md#use-it-from-other-agents-mcp)，并只连接可信客户端。

## 上游、版本与许可

- **上游项目：**[walidboulanouar/freefall](https://github.com/walidboulanouar/freefall)
- **当前同步基线：**[`ac5e2a1`](https://github.com/walidboulanouar/freefall/commit/ac5e2a1583e22b1880f7be0a0b0fdbf754558fe0)（上游程序版本 `0.3.0`）
- **许可证：**保留上游 MIT [LICENSE](LICENSE)；中文版说明和社区扩展来源见 [UPSTREAM.md](UPSTREAM.md)。
- **非官方声明：**Freefall 名称与标识用于指明项目来源，不表示本仓库由上游作者发布或背书。

如发现翻译问题或中转兼容问题，可在本仓库提交 Issue；涉及上游原版的问题，请优先向[上游仓库](https://github.com/walidboulanouar/freefall)反馈。
