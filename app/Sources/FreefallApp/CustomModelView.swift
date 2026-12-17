import FreefallClient
import FreefallCore
import SwiftUI

/// Shared by Settings and the manual setup step. Profiles can be edited or
/// deleted without first routing a running session through them.
struct CustomModelControls: View {
    @ObservedObject var state: AppState
    @Binding var editor: CustomModel?

    private var onlyProfile: CustomModel? { state.customModels.count == 1 ? state.customModels.first : nil }
    private var savedTitle: String {
        if let selected = state.activeCustom { return selected.name }
        if let onlyProfile { return "已保存：\(onlyProfile.name)" }
        return "已保存的自定义模型（\(state.customModels.count)）"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                if !state.customModels.isEmpty {
                    Menu {
                        ForEach(state.customModels) { profile in
                            Button { state.selectCustom(profile.id) } label: {
                                if profile.id == state.activeCustom?.id { Label(profile.name, systemImage: "checkmark") }
                                else { Text(profile.name) }
                            }
                        }
                        Divider()
                        Menu("编辑或删除") {
                            ForEach(state.customModels) { profile in
                                Button(profile.name) { editor = profile }
                            }
                        }
                    } label: {
                        Text(verbatim: savedTitle).lineLimit(1)
                    }
                    .frame(maxWidth: 215)
                    .accessibilityLabel("选择自定义模型配置")
                    if let profile = state.activeCustom ?? onlyProfile {
                        Button("编辑") { editor = profile }.help("编辑自定义模型：\(profile.name)")
                    }
                }
                Spacer(minLength: 0)
                Button { editor = CustomModel() } label: {
                    Label("添加自定义模型", systemImage: "plus")
                }.accessibilityHint("配置兼容 OpenAI 或 Anthropic 的中转接口")
            }
            if let profile = state.activeCustom {
                Text("\(profile.format.title) · \(profile.baseURL)")
                    .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .sheet(item: $editor) { CustomModelEditor(state: state, draft: $0) }
    }
}

struct CustomModelEditor: View {
    @ObservedObject var state: AppState
    @ViewState var draft: CustomModel
    @ViewState private var key = ""
    @ViewState private var showingModels = false
    @ViewState private var checking = false
    @ViewState private var result: String?
    @ViewState private var passed = false
    @ViewState private var removing = false
    @Environment(\.dismiss) private var dismiss

    private var original: CustomModel? { state.customModels.first { $0.id == draft.id } }
    private var secret: String { key.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var base: String? { try? draft.normalizedBase() }
    private var keepKey: Bool { original != nil && original?.baseURL == base && state.keyIsSaved(draft.account) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(original == nil ? "添加自定义模型" : "编辑自定义模型").font(.title2.bold())
            Text("仅用于任务规划。语音识别、实时模式和语音播报仍使用各自的配置。")
                .font(.callout).foregroundStyle(.secondary)
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
                GridRow { Text("配置名称"); TextField("例如：工作中转", text: $draft.name) }
                GridRow {
                    Text("接口格式")
                    Picker("接口格式", selection: $draft.format) {
                        ForEach(CustomModel.Format.allCases, id: \.self) { Text($0.title).tag($0) }
                    }.labelsHidden()
                }
                GridRow { Text("基础地址"); TextField("https://api.example.com/v1", text: $draft.baseURL) }
                GridRow {
                    Text("API 密钥")
                    SecureField(keepKey ? "已存入钥匙串，留空沿用" : "粘贴该地址的 API 密钥", text: $key)
                }
                GridRow {
                    Text("模型 ID")
                    HStack {
                        TextField("从列表选择或手动输入", text: $draft.model)
                        Button("获取模型") { showingModels = true }
                            .help("使用当前地址和密钥获取模型列表，不发送图片或任务。")
                            .popover(isPresented: $showingModels) {
                                CustomModelList(current: draft.model, load: { [draft, secret] in
                                    let token = try state.customRequestKey(draft, key: secret)
                                    return try await CustomModelCatalog.fetch(draft, key: token)
                                }, select: { id in
                                    draft.model = id
                                    showingModels = false
                                })
                            }
                    }
                }
            }
            .textFieldStyle(.roundedBorder)
            .disabled(checking)
            VStack(alignment: .leading, spacing: 5) {
                if let base {
                    Text("请求地址：\(base + draft.format.path)").textSelection(.enabled)
                } else {
                    Text("只填域名时会补上 /v1；如有路径前缀，请填写完整基础地址。")
                }
                Text("测试仅发送一张生成的色块图和一条简短指令，可能产生少量费用。实际使用时，屏幕和任务内容可能由中转服务转发给其他厂商。请只使用可信地址。")
            }
            .foregroundStyle(.secondary).font(.callout).fixedSize(horizontal: false, vertical: true)
            if let result {
                Label(result, systemImage: passed ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(passed ? Color.green : Color.orange).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack {
                if original != nil { Button("删除…", role: .destructive) { removing = true } }
                Button(checking ? "正在测试…" : "测试连接", action: test)
                if checking { ProgressView().controlSize(.small) }
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存并使用") {
                    do {
                        try state.saveCustom(draft, key: secret)
                        dismiss()
                    } catch { fail(error) }
                }.keyboardShortcut(.defaultAction)
            }.disabled(checking)
        }
        .padding(22).frame(width: 526)
        .interactiveDismissDisabled(checking)
        .onChange(of: draft) { _, _ in result = nil }
        .onChange(of: draft.baseURL) { _, _ in showingModels = false }
        .onChange(of: draft.format) { _, _ in showingModels = false }
        .onChange(of: key) { _, _ in result = nil; showingModels = false }
        .alert("删除“\(original?.name ?? "")”？", isPresented: $removing) {
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) {
                do { try state.deleteCustom(draft.id); dismiss() } catch { fail(error) }
            }
        } message: {
            Text(state.activeCustom?.id == draft.id ? "同时删除钥匙串中的密钥，并切回演示模型。" : "同时删除钥匙串中的密钥。")
        }
    }

    private func fail(_ error: Error) {
        passed = false
        result = error.localizedDescription
    }

    private func test() {
        do {
            let profile = try draft.validated()
            let token = try state.customRequestKey(draft, key: secret)
            checking = true
            result = nil
            Task { @MainActor in
                let code = await CustomModelProbe.run(profile, key: token)
                passed = code == "ok"
                result = CustomModelProbe.message(code)
                checking = false
            }
        } catch { fail(error) }
    }
}

/// Fetch only when the user opens the list, never while typing an address or
/// pasting a key. Closing the popover cancels the task and drops its results.
struct CustomModelList: View {
    typealias Entry = CustomModelCatalog.Entry
    let current: String
    let load: @MainActor () async throws -> [Entry]
    let select: (String) -> Void
    @ViewState private var entries: [Entry] = []
    @ViewState private var search = ""
    @ViewState private var refresh = 0
    @ViewState private var errorMessage: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let filtered = entries.filter { $0.matches(search) }
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(entries.isEmpty ? "可用模型" : "可用模型（\(filtered.count)/\(entries.count)）").font(.headline)
                Spacer()
                Button("刷新") { refresh += 1 }.disabled(entries.isEmpty && errorMessage == nil)
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button("返回手动输入") { dismiss() }
            } else if entries.isEmpty {
                ProgressView("正在获取模型…").frame(maxWidth: .infinity, minHeight: 90)
            } else {
                TextField("搜索模型 ID 或名称", text: $search).textFieldStyle(.roundedBorder)
                    .onSubmit { if filtered.count == 1 { select(filtered[0].id) } }
                if filtered.isEmpty {
                    Text("没有匹配的模型，可更换关键词或手动输入。").foregroundStyle(.secondary)
                }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(filtered) { entry in
                            Button { select(entry.id) } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(verbatim: entry.id).font(.body.monospaced()).lineLimit(1).truncationMode(.middle)
                                        if let name = entry.displayName { Text(verbatim: name).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                                    }
                                    Spacer(minLength: 4)
                                    if current == entry.id { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
                                }
                                .padding(6).contentShape(Rectangle())
                            }.buttonStyle(.plain).help(entry.id)
                            Divider()
                        }
                    }
                }.frame(height: 210)
                Text("请选支持图片输入和流式回复的模型。选中后仍需保存。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(14).frame(width: 386)
        .task(id: refresh) {
            entries = []
            errorMessage = nil
            do {
                let models = try await load()
                if !Task.isCancelled { entries = models }
            } catch {
                if !Task.isCancelled { errorMessage = error.localizedDescription }
            }
        }
    }
}
