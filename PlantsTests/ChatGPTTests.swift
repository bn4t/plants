import Security
import XCTest
@testable import Plants

@MainActor
final class ChatGPTTests: XCTestCase {
    func testChatGPTPhotoRequestUsesOnlyPlanEndpointAndNoStorage() throws {
        let request = try ChatGPT.photoRequest(
            token: "test-token", model: "vision", photo: Data([1,2,3]),
            prompt: "Check", schema: PhotoAdjustment.schema
        )
        XCTAssertEqual(request.url?.absoluteString, "https://api.openai.com/v1/responses")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-token")
        let body = try XCTUnwrap(request.httpBody)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(json["store"] as? Bool, false)
        XCTAssertEqual(json["stream"] as? Bool, true)
        XCTAssertEqual(json["model"] as? String, "vision")
        let input = try XCTUnwrap((json["input"] as? [[String:Any]])?.first)
        let image = try XCTUnwrap((input["content"] as? [[String:String]])?.last)
        XCTAssertEqual(image["image_url"], "data:image/jpeg;base64,AQID")
    }

    func testChatGPTIdentityChecksSignatureAudienceAndNonce() throws {
        func base64URL(_ data: Data) -> String {
            data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        }
        let attributes: [String:Any] = [kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
                                        kSecAttrKeySizeInBits as String: 2048]
        let key = try XCTUnwrap(SecKeyCreateRandomKey(attributes as CFDictionary, nil))
        let publicKey = try XCTUnwrap(SecKeyCopyPublicKey(key))
        // This temporary 2048-bit test key has a fixed-width modulus and the platform's standard exponent.
        let der = try XCTUnwrap(SecKeyCopyExternalRepresentation(publicKey, nil)) as Data
        let modulus = base64URL(Data(der.dropLast(5).suffix(256)))
        let keys = Data(#"{"keys":[{"kid":"test","kty":"RSA","n":"\#(modulus)","e":"AQAB"}]}"#.utf8)
        let header = base64URL(Data(#"{"kid":"test","alg":"RS256"}"#.utf8))
        func signedToken(audience: Any, party: String? = nil, expires: Int = 4102444800,
                         issuer: String = "https://auth.openai.com") throws -> String {
            var claims: [String: Any] = [
                "iss": issuer, "aud": audience, "sub": "sample", "nonce": "fresh", "exp": expires
            ]
            claims["azp"] = party
            let message = header + "." + base64URL(try JSONSerialization.data(withJSONObject: claims))
            let signature = try XCTUnwrap(SecKeyCreateSignature(
                key, .rsaSignatureMessagePKCS1v15SHA256, Data(message.utf8) as CFData, nil
            )) as Data
            return message + "." + base64URL(signature)
        }
        func verify(_ jwt: String) throws -> ChatGPTIdentity {
            try ChatGPTIdentity.verify(jwt, client: "app", nonce: "fresh", jwks: keys)
        }

        let jwt = try signedToken(audience: ["app"])
        XCTAssertEqual(try verify(jwt).sub, "sample")
        XCTAssertEqual(try verify(signedToken(audience: "app")).sub, "sample")
        XCTAssertEqual(try verify(signedToken(audience: ["app"], party: "app")).sub, "sample")
        XCTAssertThrowsError(try verify(signedToken(audience: ["app"], party: "other")))
        XCTAssertThrowsError(try verify(signedToken(audience: ["app", "other"])))
        XCTAssertThrowsError(try verify(signedToken(audience: [String]())))
        XCTAssertThrowsError(try verify(signedToken(audience: 42)))
        XCTAssertThrowsError(try verify(signedToken(audience: "app", expires: 1)))
        XCTAssertThrowsError(try verify(signedToken(audience: "app", issuer: "https://example.com")))
        XCTAssertThrowsError(try ChatGPTIdentity.verify(jwt, client: "other", nonce: "fresh", jwks: keys))
        XCTAssertThrowsError(try ChatGPTIdentity.verify(jwt, client: "app", nonce: "stale", jwks: keys))
        XCTAssertThrowsError(try ChatGPTIdentity.verify(jwt + "a", client: "app", nonce: "fresh", jwks: keys))
    }

    func testChatGPTRegistrationBindsStateClientAndPermission() throws {
        let url = URL(string: "http://127.0.0.1:9090/auth/callback?code=a&state=s&client_id=client")!
        XCTAssertEqual(try ChatGPT.registration(url, state: "s", previous: nil).client, "client")
        XCTAssertThrowsError(try ChatGPT.registration(url, state: "other", previous: nil))
        XCTAssertThrowsError(try ChatGPT.registration(url, state: "s", previous: "other"))
        XCTAssertFalse(ChatGPT.permitted("openid profile resource.invoke"))
        XCTAssertTrue(ChatGPT.permitted("offline_access resource.invoke chatgpt.tokens.use.direct"))
    }

    func testChatGPTUsesOnlyCompletedOutput() throws {
        let partial = #"data: {"type":"response.output_text.delta","delta":"wrong"}"#
        XCTAssertThrowsError(try ChatGPT.completedText(Data(partial.utf8)))
        let final = #"data: {"type":"response.completed","response":{"output":[{"type":"message","content":[{"type":"output_text","text":"ok"}]}]}}"#
        XCTAssertEqual(try ChatGPT.completedText(Data((partial + "\r\n\r\n" + final).utf8)), "ok")
    }

    func testChatGPTCallbackUsesLiteralLoopbackAndIgnoresBadState() async throws {
        let listener = LocalOAuthCallbackServer(chatGPTState: "good")
        defer { listener.stop() }
        let callback = try await listener.start()
        XCTAssertEqual(callback.host, "127.0.0.1")
        XCTAssertEqual(callback.path, "/auth/callback")
        let bad = callback.appending(queryItems: [.init(name: "state", value: "other")])
        let (_, rejected) = try await URLSession.shared.data(from: bad)
        XCTAssertEqual((rejected as? HTTPURLResponse)?.statusCode, 404)
        let duplicate = bad.appending(queryItems: [.init(name: "state", value: "good")])
        let (_, multiple) = try await URLSession.shared.data(from: duplicate)
        XCTAssertEqual((multiple as? HTTPURLResponse)?.statusCode, 404)
        let good = callback.appending(queryItems: [
            .init(name: "state", value: "good"), .init(name: "code", value: "test"),
            .init(name: "client_id", value: "app")
        ])
        _ = try await URLSession.shared.data(from: good)
        let result = try await listener.waitForCallback()
        XCTAssertEqual(result, good)
        let grant = try ChatGPT.registration(result, state: "good", previous: nil)
        XCTAssertEqual(grant.client, "app")
        XCTAssertEqual(grant.code, "test")
    }

    func testPKCEUsesS256() {
        let verifier = ChatGPTBrowser.makeCodeVerifier()
        XCTAssertEqual(verifier.count, 43)
        XCTAssertNotNil(verifier.range(of: "^[A-Za-z0-9_-]+$", options: .regularExpression))
        XCTAssertEqual(
            ChatGPTBrowser.codeChallenge(
                for: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
            ),
            "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"
        )
    }

    func testReturningRegistrationUsesOnlyTheExpectedClient() throws {
        let url = URL(string: "http://127.0.0.1:8999/auth/callback?code=test&state=s")!
        XCTAssertEqual(try ChatGPT.registration(url, state: "s", previous: "app").client, "app")
        XCTAssertThrowsError(try ChatGPT.registration(url, state: "s", previous: nil))
        for field in ["state", "code", "error"] {
            let ambiguous = url.appending(queryItems: [.init(name: field, value: "extra")])
            XCTAssertThrowsError(try ChatGPT.registration(ambiguous, state: "s", previous: "app"))
        }
    }

    func testIdentificationRequestUsesStrictSchema() throws {
        let request = try ChatGPT.photoRequest(
            token: "test", model: "vision", photo: Data([1]),
            prompt: PlantIdentification.prompt(hemisphere: .northern, month: "June"),
            schema: PlantIdentification.schema
        )
        XCTAssertEqual(request.url?.absoluteString, "https://api.openai.com/v1/responses")
        let data = try XCTUnwrap(request.httpBody)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let text = try XCTUnwrap(body["text"] as? [String: Any])
        let format = try XCTUnwrap(text["format"] as? [String: Any])
        XCTAssertEqual(format["type"] as? String, "json_schema")
        XCTAssertEqual(format["strict"] as? Bool, true)
        let schema = try XCTUnwrap(format["schema"] as? [String: Any])
        XCTAssertEqual(schema["additionalProperties"] as? Bool, false)
        let properties = try XCTUnwrap(schema["properties"] as? [String: Any])
        XCTAssertEqual(Set(try XCTUnwrap(schema["required"] as? [String])), Set(properties.keys))
    }

    func testIdentificationClampsIntervals() throws {
        let response = try identification(spring: 0, summer: 200, fertilizer: 500)
        let result = try PlantIdentification.parse(response)
        XCTAssertEqual(result.wateringIntervalSpring, 1)
        XCTAssertEqual(result.wateringIntervalSummer, 60)
        XCTAssertEqual(result.fertilizingIntervalDaysGrowingSeason, 120)
        XCTAssertEqual(result.commonName, "Swiss Cheese Plant")
    }

    func testLowConfidenceIsPreserved() throws {
        let response = try identification(confidence: "low")
        XCTAssertEqual(try PlantIdentification.parse(response).confidence, .low)
    }

    func testUnusableIdentificationIsRejected() throws {
        XCTAssertThrowsError(try PlantIdentification.parse("{}"))
        XCTAssertThrowsError(try PlantIdentification.parse(identification(confidence: "guess")))
        let invalid = try identification().replacingOccurrences(of: "bright_indirect", with: "undefined")
        XCTAssertThrowsError(try PlantIdentification.parse(invalid))
    }

    private func identification(
        confidence: String = "high",
        spring: Int = 8,
        summer: Int = 7,
        autumn: Int = 10,
        winter: Int = 14,
        fertilizer: Int = 30
    ) throws -> String {
        let identification: [String: Any] = [
            "scientific_name": "Monstera deliciosa",
            "common_name": "Swiss Cheese Plant",
            "confidence": confidence,
            "watering_trigger": "Water when the top 3 cm are dry",
            "watering_interval_spring": spring,
            "watering_interval_summer": summer,
            "watering_interval_autumn": autumn,
            "watering_interval_winter": winter,
            "fertilizing_interval_days_growing_season": fertilizer,
            "fertilizing_notes": "Feed moist potting mix and follow the product label",
            "light_requirement": "bright_indirect",
            "toxicity_note": "Keep away from pets",
            "care_note": "Provide climbing support"
        ]
        let contentData = try JSONSerialization.data(withJSONObject: identification)
        return String(decoding: contentData, as: UTF8.self)
    }
}
