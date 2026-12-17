import Foundation
import FreefallCore
import Testing
@testable import FreefallClient

@Suite struct CustomModelCatalogTests {
    @Test func openAIFormatsUseTheRelayNotTheVendorAndNeedNoModelOrName() async throws {
        for format in [CustomModel.Format.responses, .chat] {
            let draft = CustomModel(format: format, baseURL: "https://Relay.example/team/v1" + format.path + "/")
            let models = try await CustomModelCatalog.fetch(draft, key: "synthetic") { request in
                #expect(request.url?.absoluteString == "https://relay.example/team/v1/models")
                #expect(request.httpMethod == "GET" && request.httpBody == nil)
                #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer synthetic")
                #expect(request.value(forHTTPHeaderField: "x-api-key") == nil)
                return (200, Data(#"{"data":[{"id":"z"},{"id":"org/Vision:2","display_name":"图像模型"},{"id":"z "},{"id":"bad\nid"},null,{}]}"#.utf8))
            }
            #expect(models.map(\.id) == ["org/Vision:2", "z"])
            let first = try #require(models.first)
            #expect(first.matches(" vision ") && first.matches("图像") && first.matches(""))
            #expect(!first.matches("unknown"))
        }
    }

    @Test func anthropicPaginationStaysAtTheConfiguredGateway() async throws {
        let draft = CustomModel(format: .messages, baseURL: "https://relay.example")
        var calls = 0
        let entries = try await CustomModelCatalog.fetch(draft, key: "test-only") { request in
            let url = try #require(request.url)
            #expect(url.host == "relay.example" && url.path == "/v1/models")
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
            #expect(request.value(forHTTPHeaderField: "x-api-key") == "test-only")
            #expect(request.value(forHTTPHeaderField: "anthropic-version") == "2023-06-01")
            calls += 1
            if calls == 1 {
                #expect(url.query == nil)
                return (200, Data(#"{"data":[{"id":"a"}],"has_more":true,"last_id":"a&b=c","next":"https://other.example"}"#.utf8))
            }
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
            #expect(items == [URLQueryItem(name: "after_id", value: "a&b=c")])
            return (200, Data(#"{"data":[{"id":"a"},{"id":"b"}],"has_more":false}"#.utf8))
        }
        #expect(calls == 2 && entries.map(\.id) == ["a", "b"])
    }

    @Test func alternateRelayShapesAndNoImplicitSelection() async throws {
        let draft = CustomModel(baseURL: "http://127.0.0.1:9000/", model: "keep-this")
        for json in [#"{"models":["b",{"model":"a"}]}"#, #"["a", "b"]"#] {
            let entries = try await CustomModelCatalog.fetch(draft, key: "fake") { request in
                #expect(request.url?.absoluteString == "http://127.0.0.1:9000/v1/models")
                return (200, Data(json.utf8))
            }
            #expect(entries.map(\.id) == ["a", "b"] && draft.model == "keep-this")
        }
    }

    @Test func missingCredentialsAndUnsafeAddressesNeverSend() async {
        for (url, key) in [("", "key"), ("http://external.example", "key"), ("https://relay.example", ""),
                           ("https://relay.example", "key\nheader"), ("https://relay.example?key=1", "key")] {
            await #expect(throws: CustomModel.Invalid.self) {
                try await CustomModelCatalog.fetch(CustomModel(baseURL: url), key: key) { _ in
                    Issue.record("unexpected request"); return (200, Data())
                }
            }
        }
    }

    @Test func errorsAreLocalAndDoNotExposeServerMessagesOrFollowRedirects() async {
        let draft = CustomModel(baseURL: "https://relay.example")
        for (status, body) in [(302, ""), (401, "private message"), (404, ""), (429, ""), (503, ""),
                               (200, "not-json"), (200, #"{"data":[]}"#), (200, #"{"error":"private message"}"#),
                               (200, #"{"data":["a"],"has_more":true,"last_id":"a"}"#)] {
            var calls = 0
            do {
                _ = try await CustomModelCatalog.fetch(draft, key: "fake") { _ in
                    calls += 1
                    return (status, Data(body.utf8))
                }
                Issue.record("expected a failure")
            } catch {
                #expect(error is CustomModel.Invalid && !error.localizedDescription.contains("private message"))
                #expect(calls == (body.contains("has_more") ? 2 : 1))
            }
        }
    }
}
