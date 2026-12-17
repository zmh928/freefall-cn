import Testing
@testable import FreefallCore

/// The on-device speech fallback sends nothing, and the disclosure page says so.
@Suite struct OnDeviceSpeechDisclosureTests {
    @Test func theDisclosureNamesAppleSpeechAsOnThisMac() {
        #expect(Disclosure.onDeviceSpeech.contains("Apple 语音识别将在这台 Mac 上完成转写"))
        #expect(Disclosure.onDeviceSpeech.contains("不会上传语音"))
        // It is never a recipient: the company list stays what the models send to.
        #expect(!Disclosure.recipients(provider: "OpenAI", model: nil, liveProvider: nil, openAIKey: true).contains("Apple"))
    }
}
