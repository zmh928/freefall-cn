import Foundation
import FreefallClient
import FreefallCore

/// Picker values only. Names can match a built-in provider and must not be
/// used as provider identifiers or written back into preferences.
enum ProviderChoice: Hashable {
    case builtIn(String), custom(UUID), addCustom
}

extension AppState {
    /// Most recently chosen profile first. Switching to a built-in provider
    /// keeps that selection for the next time the user chooses Custom.
    var activeCustom: CustomModel? { provider == CustomModel.providerName ? customModels.first : nil }
    var providerChoice: ProviderChoice {
        if let activeCustom { return .custom(activeCustom.id) }
        return provider == CustomModel.providerName ? .addCustom : .builtIn(provider)
    }

    static let customBrainNote = "自定义模型需要由 Freefall 自动启动本机脑端服务。请启用自动启动，并关闭占用该端口的外部服务。"

    func selectCustom(_ id: UUID) {
        guard let profile = customModels.first(where: { $0.id == id }), activeCustom != profile else { return }
        activate(profile)
    }

    private func activate(_ profile: CustomModel) {
        customModels = [profile] + customModels.filter { $0.id != profile.id }
        provider = CustomModel.providerName
        model = profile.model
        applyBrainSettings()
    }

    /// Listing, probing and saving all enforce the same destination boundary.
    /// Do not require a name or model ID for discovery, or read a saved key
    /// until the normalized address has been checked against the saved profile.
    private func checkCustomKey(_ draft: CustomModel, key: String) throws {
        let base = try draft.normalizedBase()
        if key.isEmpty {
            let previous = customModels.first { $0.id == draft.id }
            guard previous?.baseURL == base else {
                throw CustomModel.Invalid(previous == nil ? "请填写 API 密钥。" : "地址已变更，请重新输入该地址的密钥。")
            }
            guard keyIsSaved(draft.account) else { throw CustomModel.Invalid("请重新填写 API 密钥。") }
        } else if !key.utf8.allSatisfy({ (33...126).contains($0) }) {
            throw CustomModel.Invalid("密钥只能包含英文字母、数字和半角符号。")
        }
    }

    func customRequestKey(_ draft: CustomModel, key: String) throws -> String {
        try checkCustomKey(draft, key: key)
        if !key.isEmpty { return key }
        guard let stored = brainKeys([draft.account])[draft.account], !stored.isEmpty else {
            throw CustomModel.Invalid("无法读取密钥，请重新填写。")
        }
        return stored
    }

    func checkCustom(_ draft: CustomModel, key: String) throws -> CustomModel {
        let profile = try draft.validated()
        try checkCustomKey(draft, key: key)
        return profile
    }

    func saveCustom(_ draft: CustomModel, key: String,
                    write: (String, String) -> Bool = KeychainStore.save) throws {
        let profile = try checkCustom(draft, key: key)
        guard !customModels.contains(where: { $0.id != profile.id && $0.name == profile.name }) else {
            throw CustomModel.Invalid("已有同名配置，请换一个名称。")
        }
        if !key.isEmpty {
            guard write(key, profile.account) else { throw CustomModel.Invalid("无法保存到钥匙串，请重试。") }
            AppState.keyPresence.clear()
        }
        activate(profile)
    }

    func deleteCustom(_ id: UUID, remove: (String) -> Bool = KeychainStore.delete) throws {
        guard let profile = customModels.first(where: { $0.id == id }) else { return }
        guard remove(profile.account) else { throw CustomModel.Invalid("无法删除钥匙串中的密钥，已保留配置。") }
        AppState.keyPresence.clear()
        let selected = activeCustom?.id == id
        if customModels.first?.id == id, defaults.string(forKey: "providerBeforeChatGPT") == CustomModel.providerName {
            defaults.removeObject(forKey: "providerBeforeChatGPT")
            defaults.removeObject(forKey: "modelBeforeChatGPT")
        }
        customModels.removeAll { $0.id == id }
        if selected { chooseModel("Demo") }  // never switch to another paid gateway implicitly
    }
}
