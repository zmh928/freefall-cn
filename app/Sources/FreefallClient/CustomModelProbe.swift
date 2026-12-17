import Foundation
import FreefallCore

/// Use the installed brain's actual adapter, not a second implementation or
/// a /models request. Never show arbitrary output from the subprocess.
public enum CustomModelProbe {
    public static func run(_ profile: CustomModel, key: String) async -> String {
        guard let command = try? BrainProcess.tool([]) else { return "unavailable" }
        let env = BrainLaunch.childEnvironment(base: ProcessInfo.processInfo.environment,
                                                keys: [profile.account: key], custom: profile)
        let runner = UpdateCheck.Runner(command: command, environment: env)
        let args = ["-m", "freefall.providers.custom", profile.model]
        guard let data = runner.run(args, timeout: 45) else { return "timeout" }
        let code = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return code.isEmpty ? "unavailable" : code
    }

    public static func message(_ code: String) -> String {
        switch code {
        case "ok": return "测试通过：已识别测试图，并通过流式接口返回有效的 Freefall 指令。"
        case "http:401", "http:403", "relay:auth": return "鉴权失败，请检查密钥和模型访问权限。"
        case "http:402", "http:429": return "额度不足或请求过于频繁，请检查中转账户。"
        case "http:404", "relay:model": return "未找到接口或模型，请核对请求地址和模型 ID。"
        case "http:400", "http:422", "relay:request": return "请求被拒绝，请确认接口格式、模型 ID 及图片输入支持。"
        case "relay:quota": return "中转账户额度不足，请检查余额和额度。"
        case "relay:rate": return "中转接口限制了请求频率，请稍后重试。"
        case "relay:temporary": return "中转或上游服务暂时不可用，请稍后重试。"
        case "relay:image": return "模型未接受图片，请确认所选模型和中转线路支持图片输入。"
        case "relay:limit": return "模型回复达到长度上限，请检查接口的输出限制。"
        case "relay:refusal": return "模型拒绝了本次请求，未完成测试。"
        case "relay:unknown": return "中转接口返回错误，未识别出具体原因。请检查中转服务的请求日志。"
        case "timeout": return "连接超时，请检查网络或稍后重试。"
        case "network": return "无法连接，请检查网络、地址和证书。"
        case "stream": return "未收到有效的流式回复，请检查接口格式和模型的流式输出能力。"
        case "command": return "收到回复，但未返回预期的 Freefall 指令。"
        case "vision": return "指令格式正确，但未识别测试图。请确认模型支持图片输入。"
        case "unavailable": return "无法运行连接测试，请检查本机脑端服务是否已更新。"
        default:
            if code.range(of: #"^http:[0-9]{3}$"#, options: .regularExpression) != nil {
                return "中转服务返回 HTTP \(code.suffix(3))，请检查服务状态和请求地址。"
            }
            return "测试未通过，请检查配置和中转服务的返回格式。"
        }
    }
}
