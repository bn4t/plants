import Foundation
import Security

struct ChatGPTIdentity: Decodable {
    let sub: String
    let email: String?
    let iss: String
    private let aud: Audience
    private let azp: String?
    let exp: TimeInterval
    let nonce: String

    // OpenID Connect allows a string or an array. This app trusts only its own issued client.
    private struct Audience: Decodable {
        let values: [String]

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let value = try? container.decode(String.self) {
                values = [value]
            } else {
                values = try container.decode([String].self)
            }
        }
    }

    enum VerificationError: String, LocalizedError {
        case signingKey = "signing key"
        case signature
        case claims = "account details"
        case issuer
        case audience = "app registration"
        case expired = "expired sign-in"
        case nonce = "sign-in request"

        var errorDescription: String? {
            "ChatGPT verification failed (\(rawValue)). Please start sign-in again."
        }
    }

    private struct Header: Decodable { let alg, kid: String }
    private struct Keys: Decodable {
        struct Key: Decodable { let kid, kty: String; let n, e, use, alg: String? }
        let keys: [Key]
    }

    static func verify(_ jwt: String, client: String, nonce: String, jwks: Data) throws -> Self {
        let parts = jwt.split(separator: ".", omittingEmptySubsequences: false)
        let decoder = JSONDecoder()
        guard parts.count == 3, let header = decode(String(parts[0])),
              let meta = try? decoder.decode(Header.self, from: header), meta.alg == "RS256",
              let key = (try? decoder.decode(Keys.self, from: jwks))?.keys.first(where: {
                  $0.kid == meta.kid && $0.kty == "RSA" && ($0.use ?? "sig") == "sig" && ($0.alg ?? "RS256") == "RS256"
              }),
              let n = key.n.flatMap(decode), let e = key.e.flatMap(decode),
              (256...1024).contains(n.count), (1...8).contains(e.count),
              let signature = decode(String(parts[2])), let payload = decode(String(parts[1]))
        else { throw VerificationError.signingKey }

        // Security expects a PKCS#1 public key (a DER sequence of two unsigned integers).
        func der(_ tag: UInt8, _ bytes: Data) -> Data {
            let size = bytes.count
            let length: [UInt8] = size < 128 ? [UInt8(size)] : [0x82, UInt8(size >> 8), UInt8(size & 255)]
            return Data([tag] + length) + bytes
        }
        func integer(_ bytes: Data) -> Data {
            der(2, bytes.first! >= 128 ? Data([0]) + bytes : bytes)
        }
        let attributes = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic] as CFDictionary
        guard let publicKey = SecKeyCreateWithData(der(0x30, integer(n) + integer(e)) as CFData, attributes, nil)
        else { throw VerificationError.signingKey }
        guard SecKeyVerifySignature(publicKey, .rsaSignatureMessagePKCS1v15SHA256,
                                    Data(parts.prefix(2).joined(separator: ".").utf8) as CFData, signature as CFData, nil)
        else { throw VerificationError.signature }
        guard let claims = try? decoder.decode(Self.self, from: payload), !claims.sub.isEmpty
        else { throw VerificationError.claims }
        guard claims.iss == "https://auth.openai.com" else { throw VerificationError.issuer }
        guard !client.isEmpty, claims.aud.values == [client], claims.azp == nil || claims.azp == client
        else { throw VerificationError.audience }
        guard claims.exp > Date.now.timeIntervalSince1970 else { throw VerificationError.expired }
        guard !nonce.isEmpty, claims.nonce == nonce else { throw VerificationError.nonce }
        return claims
    }

    private static func decode(_ encoded: String) -> Data? {
        var base = encoded.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while !base.count.isMultiple(of: 4) { base += "=" }
        return Data(base64Encoded: base)
    }
}
