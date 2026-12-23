import FreefallClient
import FreefallCore
import SwiftUI

/// Settings: 700 x 520, sidebar + grouped forms.
struct SettingsView: View {
    enum Pane: String, CaseIterable, Identifiable {
        case general = "常规", voice = "语音", models = "模型", safety = "安全", shortcuts = "快捷键", privacy = "隐私", about = "关于"
        var id: String { rawValue }
        var icon: (String, Color) {
            switch self {
            case .general: return ("gearshape.fill", .gray)
            case .voice: return ("mic.fill", P.canopy)
            case .models: return ("cpu", P.sky)
            case .safety: return ("shield.fill", P.hold)
            case .shortcuts: return ("command", .gray)
            case .privacy: return ("lock.fill", P.landed)
            case .about: return ("info", .gray)
            }
        }
    }

    @ObservedObject var state: AppState
    @ViewState var pane: Pane? = .general
    @ViewState var customEditor: CustomModel?
    @StateObject var mic = MicrophonePermission()
    @StateObject var appNotes = AppNotesModel()
    @ViewState var reportNote: String?
    @ViewState var noteApp = ""
    @ViewState var noteText = ""
    /// The app whose notes Remove is about to delete (asks first).
    @ViewState var removeNotesApp: String?

    var body: some View {
        NavigationSplitView {
            List(Pane.allCases, selection: $pane) { p in
                Label {
                    Text(p.rawValue).font(T.body)
                } icon: {
                    Image(systemName: p.icon.0).font(.system(size: 10, weight: .semibold)).foregroundStyle(.white)
                        .frame(width: 20, height: 20)
                        .background(RoundedRectangle(cornerRadius: 5).fill(p.icon.1.opacity(0.85)))
                }
                .tag(p)
            }
            .navigationSplitViewColumnWidth(170)
        } detail: {
            Group {
                switch pane ?? .general {
                case .general: general
                case .models: models
                case .safety: safety
                case .privacy: privacy
                case .shortcuts: shortcuts
                case .voice: voice
                case .about: about
                }
            }
            .formStyle(.grouped)
            .toggleStyle(CanopySwitch())
            .safeAreaInset(edge: .top, spacing: 0) {
                Text((pane ?? .general).rawValue).font(T.title).foregroundStyle(P.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20).padding(.top, 14)
            }
        }
        .tint(P.canopy)
        .frame(width: 700, height: 520)
    }

    var general: some View {
        Form {
            Section(header: FormHeader("行为")) {
                LabeledContent("操作模式") {
                    ModeSegments(mode: $state.mode, driveAllowed: state.driveConsent).frame(width: 320)
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text("速度").accessibilityHidden(true)
                        Spacer()
                        Text("谨慎").font(T.caption).foregroundStyle(P.ink3)
                        Slider(value: $state.speed, in: 0...1, step: 0.5).frame(width: 150)
                            .accessibilityLabel("速度")
                        Text("快速").font(T.caption).foregroundStyle(P.ink3)
                    }
                    Text("谨慎模式会在每一步后等待屏幕稳定。").font(T.callout).foregroundStyle(P.ink2)
                }
                Toggle("显示 Freefall 小助手", isOn: $state.showBuddy)
                Toggle("空闲时跟随我的光标", isOn: $state.followCursor)
            }
            Section(header: FormHeader("屏幕绘制")) {
                Toggle(isOn: $state.drawingOn) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("允许 Freefall 在屏幕上绘制")
                        Text("可以绘制方框、箭头、步骤编号、备注和文字回答。按 Esc 清除；点击单项可将其关闭。")
                            .font(T.callout).foregroundStyle(P.ink2)
                    }
                }
                Toggle(isOn: $state.drawingsVisible) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("允许模型看到 Freefall 的绘制内容")
                        Text("开启后，绘制内容会包含在屏幕截图中，模型可以核对绘制位置。隐私模式下始终不会包含绘制内容。")
                            .font(T.callout).foregroundStyle(P.ink2)
                    }
                }
                Picker("指针速度", selection: $state.cursorSpeed) {
                    Text("慢").tag(Theme.Buddy.Speed.slow)
                    Text("正常").tag(Theme.Buddy.Speed.normal)
                    Text("快速").tag(Theme.Buddy.Speed.fast)
                }
                .pickerStyle(.segmented)
            }
            startupSection
            safetySection
            brainSection
            Section(header: FormHeader("设置向导")) {
                LabeledContent("首次设置") {
                    Button("重新运行设置向导") { state.runOnboarding() }
                        .accessibilityHint("从头打开首次设置流程。现有设置和授权选择会保留。")
                }
            }
        }
    }

    var safetySection: some View {
        Section(header: FormHeader("安全")) {
            Toggle(isOn: $state.confirmRisky) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("发送、删除等操作前先询问我")
                    Text("关闭后，识别到输入凭据、签名、付款或重复发送时仍会询问。退出应用、关闭窗口或标签页的快捷键也需要确认。").font(T.callout).foregroundStyle(P.ink2)
                }
            }
            Stepper(value: $state.countdown, in: 1...10) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack { Text("倒计时"); Spacer(); Text("\(state.countdown) 秒").font(T.mono.monospacedDigit()).foregroundStyle(P.ink2) }
                    Text("等待确认的时长。如果你没有点击“立即执行”，Freefall 就不会执行该操作。").font(T.callout).foregroundStyle(P.ink2)
                }
            }
            Toggle(isOn: $state.driveConsent) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("允许接管模式")
                    Text("接管模式会使用真实鼠标和键盘。连续按两次 Esc 可停止。").font(T.callout).foregroundStyle(P.ink2)
                }
            }
            LabeledContent("停止") { Text("始终启用：连续按两次 Esc").foregroundStyle(P.ink2) }
            VStack(alignment: .leading, spacing: 4) {
                Picker("指针移动容差", selection: $state.pointerTolerance) {
                    ForEach(PointerTolerance.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                Text(state.pointerTolerance.note + " 在接管模式和预演模式中使用。").font(T.callout).foregroundStyle(P.ink2)
            }
        }
    }

    var brainSection: some View {
        Section(header: FormHeader("脑端服务")) {
            LabeledContent("脑端服务") {
                HStack(spacing: 8) {
                    statusDot
                    TextField("", text: $state.brainURL).font(T.mono).textFieldStyle(.roundedBorder).frame(width: 230)
                    if case .unreachable = state.status { Button("重试") { state.connect() } }
                }
            }
            if let note = state.brainNote {
                Text(note).font(T.callout).foregroundStyle(P.ink2).textSelection(.enabled)
            }
            Toggle(isOn: $state.autoStartBrain) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("自动启动脑端服务")
                    Text("本地脑端地址没有响应时，Freefall 会使用你选择的模型和密钥启动服务。")
                        .font(T.callout).foregroundStyle(P.ink2)
                }
            }
            LabeledContent("服务商和模型") {
                HStack {
                    Picker("服务商和模型", selection: Binding(get: { state.providerChoice }, set: { choice in
                        switch choice {
                        case .builtIn(let name): state.chooseModel(name)
                        case .custom(let id): state.selectCustom(id)
                        case .addCustom: customEditor = CustomModel()
                        }
                    })) {
                        ForEach(BrainLaunch.providers.filter { $0.name != CustomModel.providerName }, id: \.name) {
                            Text($0.displayName).tag(ProviderChoice.builtIn($0.name))
                        }
                        Divider()
                        ForEach(state.customModels) { profile in
                            Text("自定义 · \(profile.name)").tag(ProviderChoice.custom(profile.id))
                        }
                        Text("添加自定义模型…").tag(ProviderChoice.addCustom)
                    }.labelsHidden().frame(width: 150)
                    if let profile = state.activeCustom {
                        Text(profile.model).font(T.mono).lineLimit(1).truncationMode(.middle)
                            .frame(maxWidth: 150).help(profile.model)
                    } else {
                        TextField("", text: $state.model).font(T.mono).textFieldStyle(.roundedBorder).frame(width: 130)
                            .onSubmit { state.brainSettingsChanged() }
                    }
                }
            }
            CustomModelControls(state: state, editor: $customEditor)
            if state.activeCustom == nil { ModelPicksNote(provider: state.provider, model: state.model) }
            ChatGPTPlanRow(state: state)
        }
    }

    var statusDot: some View {
        let (text, color): (String, Color) = {
            switch state.status {
            case .connected: return ("已连接", P.landed)
            case .connecting: return ("正在连接", P.hold)
            case .unreachable: return ("无法访问", P.cutaway)
            case .off: return ("未连接", P.ink3)
            }
        }()
        return HStack(spacing: 5) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(text).font(T.caption).foregroundStyle(P.ink2)
        }
    }

    @ViewState var keyDraft = KeychainDraft()
    @ViewState var keyAccount = "OPENAI_API_KEY"

    var models: some View {
        Form {
            brainSection
            Section(header: FormHeader("内置服务商 API 密钥")) {
                Picker("密钥", selection: $keyAccount) {
                    ForEach(BrainLaunch.keyAccounts, id: \.self) { Text($0).font(T.mono) }
                }
                .onChange(of: keyAccount) { _, _ in
                    keyDraft = KeychainDraft()
                }
                if KeychainStore.has(account: keyAccount) && !keyDraft.replacing {
                    LabeledContent("已保存在钥匙串") {
                        Button("更换") { keyDraft.beginReplacement() }
                    }
                } else {
                    HStack {
                        SecureField("粘贴密钥", text: $keyDraft.value)
                        Button("保存") {
                            if keyDraft.save(using: { KeychainStore.save($0, account: keyAccount) }) {
                                state.keySaved(account: keyAccount)
                            }
                        }.disabled(!keyDraft.canSave)
                    }
                }
                if keyDraft.saveFailed { Text("无法保存到钥匙串，请重试。").foregroundStyle(.red) }
                Text("密钥保存在你当前账户的登录钥匙串中。Freefall 只会将所选模型的密钥（以及语音功能使用的 OpenAI 密钥）作为进程环境变量，交给它在本机启动的脑端服务；密钥仅用于对应接口的鉴权，不写入配置文件或日志。保存密钥或更换模型会重启该服务。你自行启动的脑端服务或远程服务使用各自的环境变量。")
                    .font(T.callout).foregroundStyle(P.ink2)
            }
        }
    }

    var safety: some View { Form { safetySection } }

    var privacy: some View {
        Form {
            Section(header: FormHeader("哪些数据会离开这台 Mac")) {
                Picker("共享", selection: $state.captureMode) {
                    Text("整个屏幕").tag(CaptureMode.screen)
                    Text("隐私模式：仅一个应用").tag(CaptureMode.app)
                }
                if state.captureMode == .app {
                    Picker("要共享的应用", selection: $state.privateApp) {
                        Text("选择应用").tag("")
                        ForEach(Self.appChoices(state.privateApp), id: \.self) { Text($0).tag($0) }
                    }
                }
                Text(state.sendingText + ".").font(T.callout).foregroundStyle(P.ink2)
                Text(state.captureMode == .screen
                     ? "屏幕共享包含当前显示器上的所有窗口和当前应用中的文字。语音按“语音”设置单独处理。"
                     : "只会发送该应用的窗口，其他区域会遮黑；Freefall 也只会读取和操作该应用。")
                    .font(T.callout).foregroundStyle(P.ink2)
                if state.companion.memoryEnabled {
                    Text(state.shownRecipients.isEmpty ? Disclosure.memoryLocal : Disclosure.memorySent)
                        .font(T.callout).foregroundStyle(P.ink2)
                }
                if appNotes.answer.enabled, !appNotes.answer.apps.isEmpty {
                    Text(Disclosure.appNotesLine(recipient: state.notesRecipient))
                        .font(T.callout).foregroundStyle(P.ink2)
                }
            }
            Section(header: FormHeader("模型能看到什么")) {
                Toggle("允许模型看到 Freefall 界面", isOn: $state.letModelSeeFreefall)
                Text("关闭后，Freefall 小助手、状态标签和弹出面板不会出现在屏幕截图中。").font(T.callout).foregroundStyle(P.ink2)
            }
            memorySection
            appNotesSection
            Section(header: FormHeader("权限")) {
                let granted = state.currentPermissions()
                permissionRow("屏幕录制", granted.screenRecordingWorks) {
                    PermissionsModel.open("Privacy_ScreenCapture")
                }
                permissionRow(ControlPermission.name(), granted.accessibility) {
                    PermissionsModel.open("Privacy_Accessibility")
                }
                if let note = ControlPermission.note() {
                    Text(note).font(T.callout).foregroundStyle(P.ink2)
                }
                if let stale = InputReadiness.staleGrantNote(granted) {
                    Text(stale).font(T.callout).foregroundStyle(P.ink2)
                }
                permissionRow("麦克风", mic.status == .authorized,
                              button: mic.status == .notDetermined ? "允许" : "打开") {
                    Task { await mic.resolve { PermissionsModel.open("Privacy_Microphone") } }
                }
                .disabled(mic.requesting)
                .onAppear { mic.refresh() }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    mic.refresh()
                }
            }
        }
    }

    /// Running apps for the Private mode picker, keeping the saved one listed.
    static func appChoices(_ saved: String) -> [String] {
        var apps = AppState.shareableApps()
        if !saved.isEmpty, !apps.contains(saved) { apps.insert(saved, at: 0) }
        return apps
    }

    func permissionRow(_ name: String, _ ok: Bool, button: String = "打开", action: @escaping () -> Void) -> some View {
        LabeledContent(name) {
            HStack {
                Image(systemName: ok ? "checkmark.circle.fill" : "circle").foregroundStyle(ok ? P.landed : P.ink3)
                Button(button, action: action)
            }
        }
    }

    var shortcuts: some View {
        Form {
            Section(header: FormHeader("快捷键")) {
                LabeledContent("按住说话") {
                    ShortcutRecorder(current: state.companion.talk, others: [state.companion.stop, state.companion.open],
                                     clearable: false) { s in
                        if let s { state.companion.talk = s }
                    }
                }
                LabeledContent("打开指令框") {
                    ShortcutRecorder(current: state.companion.open, others: [state.companion.talk, state.companion.stop],
                                     clearable: true) { s in
                        state.companion.open = s
                    }
                }
                if let note = state.openShortcutNote { Text(note).font(T.callout).foregroundStyle(P.cutaway) }
                LabeledContent("停止所有操作") { Keycap(text: "Esc Esc") }
                LabeledContent("备用停止快捷键") {
                    ShortcutRecorder(current: state.companion.stop, others: [state.companion.talk, state.companion.open],
                                     clearable: true) { s in
                        state.companion.stop = s
                    }
                }
                LabeledContent("确认 / 取消") { HStack { Keycap(text: "回车"); Keycap(text: "Esc") } }
                if let note = state.shortcutNote { Text(note).font(T.callout).foregroundStyle(P.cutaway) }
                Text("连续按两次 Esc 始终会停止所有操作，且无法更改。macOS 已占用的快捷键（如 Spotlight、屏幕截图和应用切换）不能使用。")
                    .font(T.callout).foregroundStyle(P.ink2)
                if state.companion.talk != .defaultTalk {
                    Button("恢复为 ⌃Space") { state.companion.talk = .defaultTalk }.buttonStyle(LinkButton())
                }
            }
        }
    }

    @ViewState var microphoneList: [AudioInputDevice] = []

    var voice: some View {
        Form {
            Section(header: FormHeader("语音")) {
                Picker("麦克风", selection: Binding(get: { state.companion.microphoneUID ?? "" },
                                                        set: { state.companion.microphoneUID = $0.isEmpty ? nil : $0 })) {
                    Text("系统默认").tag("")
                    ForEach(microphoneList) { Text($0.name).tag($0.uid) }
                    if let uid = state.companion.microphoneUID, MicrophoneChoice.resolve(uid: uid, in: microphoneList) == nil {
                        Text("未连接（使用系统默认设备）").tag(uid)
                    }
                }
                LabeledContent("格式") { Text("24 kHz 单声道，每 40 毫秒一帧").font(T.mono).foregroundStyle(P.ink2) }
                Text("按住说话快捷键时麦克风会开启；实时模式开启期间也会保持开启。选定的麦克风断开后，将改用系统默认设备。")
                    .font(T.callout).foregroundStyle(P.ink2)
            }
            Section(header: FormHeader("语音转文字")) {
                Toggle(isOn: Binding(get: { state.voiceLocal }, set: { on in state.setVoiceLocal(on) })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("语音仅保留在这台 Mac 上")
                        Text("你的语音由本机上的 Whisper 服务（\(BrainLaunch.Voice.localURL)）转换为文字，不会发送到云端。请求文字仍会发送给你选择的模型。开启此选项时，实时模式会关闭，因为实时模式会将语音传给模型。首次使用需按 README 中“语音仅保留在本机”一节设置服务。")
                            .font(T.callout).foregroundStyle(P.ink2)
                        if let m = LocalSpeechModel.named(state.speechModel) {
                            // The model wins over this switch, so off here does not mean Live can start.
                            Text("\(m.name) 已在下方“语音识别”中选中。使用该模型时，即使关闭此开关，实时模式也会保持关闭。")
                                .font(T.callout).foregroundStyle(P.ink2)
                        }
                    }
                }
                Picker("语言", selection: Binding(get: { state.voiceLanguage }, set: { code in
                    state.voiceLanguage = code
                    state.brainSettingsChanged()
                })) {
                    ForEach(BrainLaunch.Voice.languages, id: \.code) { Text($0.name).tag($0.code) }
                }
                Text("你所说的语言。该设置用于语音识别，并帮助模型理解请求，适用于 Freefall 启动的脑端服务。")
                    .font(T.callout).foregroundStyle(P.ink2)
            }
            SpeechRecognitionSection(state: state)
            Section(header: FormHeader("语音播报")) {
                Toggle(isOn: $state.voiceOn) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("朗读回答")
                        Text("默认关闭。回答始终会显示在屏幕上；开启后也会朗读回答。")
                            .font(T.callout).foregroundStyle(P.ink2)
                    }
                }
                Picker("语音引擎", selection: $state.voiceEngine) {
                    Text("在这台 Mac 上").tag(SpeechSettings.Engine.system)
                    Text("OpenAI（云端）").tag(SpeechSettings.Engine.openai)
                }
                .disabled(!state.voiceOn)
                .onChange(of: state.voiceEngine) { _, _ in state.voiceName = "" }
                Picker("语音", selection: $state.voiceName) {
                    Text("默认").tag("")
                    if state.voiceEngine == .system {
                        ForEach(SystemSpeech.voices, id: \.id) { v in Text(v.name).tag(v.id) }
                    } else {
                        ForEach(SpeechSettings.cloudVoices, id: \.self) { Text($0.capitalized).tag($0) }
                    }
                }
                .disabled(!state.voiceOn)
                HStack {
                    Text("语速").accessibilityHidden(true)
                    Spacer()
                    Text("慢").font(T.caption).foregroundStyle(P.ink3)
                    Slider(value: $state.voiceRate, in: 0...1).frame(width: 150)
                        .accessibilityLabel("语速")
                    Text("快速").font(T.caption).foregroundStyle(P.ink3)
                }
                .disabled(!state.voiceOn)
                LabeledContent("测试") {
                    Button("播放语音示例") { state.playTestReply() }
                        .accessibilityHint("使用所选语音播放一条示例，无需麦克风。")
                }
                .disabled(!state.voiceOn)
                Text(state.voiceEngine == .system
                     ? "在本机朗读：无需密钥，数据不会离开电脑。按说话快捷键或 Esc 可立即停止。"
                     : (KeychainStore.has(account: "OPENAI_API_KEY")
                        ? "回答文字会通过你的 OpenAI 密钥发送给 OpenAI，并在收到时立即朗读。按说话快捷键或 Esc 可立即停止。"
                        : "需要 OpenAI 密钥（设置 > 模型）。设置密钥前，回答会在本机朗读。"))
                    .font(T.callout).foregroundStyle(P.ink2)
            }
        }
        .onAppear { microphoneList = state.microphones.inputDevices() }
    }

    @ViewState var launchAtLogin = false
    @ViewState var launchNote: String?

    var startupSection: some View {
        Section(header: FormHeader("启动")) {
            Toggle("登录时打开 Freefall", isOn: Binding(get: { launchAtLogin }, set: { on in
                state.loginItem.set(on)
                launchAtLogin = state.loginItem.isOn
                launchNote = state.loginItem.note
            }))
            if let launchNote { Text(launchNote).font(T.callout).foregroundStyle(P.ink2) }
            Toggle(isOn: $state.updateDaily) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("每天检查更新")
                    Text("向 GitHub 查询是否有更新版本，并只通知你；未经确认不会下载。关闭后，只有在菜单栏图标的右键菜单中选择“检查更新”时才会查询。")
                        .font(T.callout).foregroundStyle(P.ink2)
                }
            }
        }
        .onAppear {
            launchAtLogin = state.loginItem.isOn
            launchNote = state.loginItem.note
        }
    }

    @ViewState var memoryContents = MemoryStore.Contents()

    var memorySection: some View {
        Section(header: FormHeader("记忆")) {
            Toggle(isOn: $state.companion.memoryEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("记住我最近的任务和偏好")
                    Text("记忆仅保存在本机 ~/.freefall/memory.json（只有你的账户可读取）。每次请求时，Freefall 会将简短摘要发送给所选模型，供其参考；除此之外不会发送其他内容。")
                        .font(T.callout).foregroundStyle(P.ink2)
                }
            }
            if memoryContents.isEmpty {
                Text("还没有记忆内容。").font(T.callout).foregroundStyle(P.ink3)
            } else {
                ForEach(memoryContents.preferences) { e in
                    LabeledContent("偏好") { Text(e.text).font(T.callout).lineLimit(2).textSelection(.enabled) }
                }
                ForEach(memoryContents.tasks) { e in
                    LabeledContent("任务") { Text(e.text).font(T.callout).lineLimit(1).truncationMode(.middle).textSelection(.enabled) }
                }
            }
            Button("清除记忆") {
                state.clearMemory()
                memoryContents = state.memory.load()
            }
            .disabled(memoryContents.isEmpty)
        }
        .onAppear { memoryContents = state.memory.load() }
    }

    /// Per-app notes (#143): the brain keeps them and sends an app's notes
    /// only while that app is the one Freefall works in or the one in front.
    var appNotesSection: some View {
        Section(header: FormHeader("单个应用的备注")) {
            Text("仅在某个应用中生效的模型指令，例如在邮件应用中如何署名。只有 Freefall 正在操作该应用或该应用位于最前方时，备注才会随请求发送；不会用于其他应用，也不会关闭操作确认。")
                .font(T.callout).foregroundStyle(P.ink2)
            Text(Disclosure.appNotesLine(recipient: state.notesRecipient)).font(T.callout).foregroundStyle(P.ink2)
            if !appNotes.answer.enabled {
                Text("脑端配置已关闭备注功能（app_notes = false），因此不会发送备注。")
                    .font(T.callout).foregroundStyle(P.ink3)
            }
            ForEach(appNotes.answer.appNames, id: \.self) { app in
                LabeledContent(app) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 2) {
                            // Keyed by position, never by the text: two equal notes
                            // would make SwiftUI log a fault that quotes them.
                            ForEach(Array((appNotes.answer.apps[app] ?? []).enumerated()), id: \.offset) { _, line in
                                Text(line).font(T.callout).lineLimit(2).textSelection(.enabled)
                            }
                        }
                        Button("删除") { removeNotesApp = app }
                            .disabled(appNotes.working)
                    }
                }
            }
            Picker("应用", selection: $noteApp) {
                Text("选择正在运行的应用").tag("")
                ForEach(appNotes.choices, id: \.self) { Text($0).tag($0) }
            }
            TextField("备注", text: $noteText, prompt: Text("单行，最多 200 个字符"))
            Button("添加备注") {
                appNotes.add(app: noteApp, note: noteText) { ok in if ok { noteText = "" } }
            }
            .disabled(appNotes.working || noteApp.isEmpty || noteText.trimmingCharacters(in: .whitespaces).isEmpty)
            if let why = appNotes.error { Text(why).font(T.callout).foregroundStyle(.red) }
        }
        .confirmationDialog(
            "删除“\(removeNotesApp ?? "此应用")”的所有备注？",
            isPresented: Binding(get: { removeNotesApp != nil }, set: { if !$0 { removeNotesApp = nil } }),
            titleVisibility: .visible
        ) {
            Button("删除所有备注", role: .destructive) {
                if let app = removeNotesApp { appNotes.remove(app: app) }
                removeNotesApp = nil
            }
            Button("取消", role: .cancel) { removeNotesApp = nil }
        } message: {
            Text("此应用的所有备注都会被删除，且无法撤销。")
        }
        .onAppear {
            appNotes.refreshChoices()
            appNotes.refresh()
        }
    }

    var about: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    DropMark(size: 36)
                    VStack(alignment: .leading) {
                        Text("Freefall").font(T.title)
                        Text("版本 \(Freefall.version)。开源，支持多种模型。").font(T.callout).foregroundStyle(P.ink2)
                    }
                }
            }
            Section(header: FormHeader("遇到问题？")) {
                HStack {
                    Button("复制诊断报告") { reportNote = state.pasteboard.write(state.diagnosticReport()) ? "已复制" : "复制失败" }
                    if let reportNote { Text(reportNote).font(T.caption).foregroundStyle(P.ink2) }
                }
                Text(DiagnosticReport.contents).font(T.callout).foregroundStyle(P.ink2)
            }
        }
    }
}
