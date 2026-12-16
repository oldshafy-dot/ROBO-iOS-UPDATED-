import Foundation

struct LicenseClientConfiguration {
    let serverBaseURL: URL
    let manifestPublicKey: Data
    let responsePublicKey: Data
    let tlsPins: [Data]

    static func load(bundle: Bundle = .main) throws -> LicenseClientConfiguration {
        _ = bundle
        let material = try RuntimeMaterial.reveal()
        return LicenseClientConfiguration(
            serverBaseURL: material.url,
            manifestPublicKey: material.key,
            responsePublicKey: material.response,
            tlsPins: material.pins
        )
    }
}

struct OperationLease: Decodable {
    let lease: String
    let expiresAt: String

    private enum CodingKeys: String, CodingKey {
        case lease
        case expiresAt = "expires_at"
    }
}

struct WritePermitRequest: Encodable {
    let requestID: String
    let packageID: String
    let sha256: String
    let action: String
    let appVersion: String
    let appBuild: String

    private enum CodingKeys: String, CodingKey {
        case requestID = "request_id"
        case packageID = "package_id"
        case sha256
        case action
        case appVersion = "app_version"
        case appBuild = "app_build"
    }
}

struct SignedWritePermit: Decodable {
    let permitBase64: String
    let signature: String

    private enum CodingKeys: String, CodingKey {
        case permitBase64 = "permit_base64"
        case signature
    }
}

struct WritePermit: Decodable {
    let scope: String
    let requestID: String
    let packageID: String
    let sha256: String
    let action: String
    let installationID: String
    let expiresAt: String
    let appVersion: String
    let appBuild: String

    private enum CodingKeys: String, CodingKey {
        case scope
        case requestID = "request_id"
        case packageID = "package_id"
        case sha256
        case action
        case installationID = "installation_id"
        case expiresAt = "expires_at"
        case appVersion = "app_version"
        case appBuild = "app_build"
    }
}

struct LicenseProfile: Codable, Equatable {
    let licenseID: String
    let maskedKey: String?
    let expiresAt: String
    let registeredDevice: String
    let udid: String?

    private enum CodingKeys: String, CodingKey {
        case licenseID = "license_id"
        case maskedKey = "masked_key"
        case expiresAt = "expires_at"
        case registeredDevice = "registered_device"
        case udid
    }
}

struct LicenseCredentials: Codable, Equatable {
    let accessToken: String
    let refreshToken: String
    let accessExpiresAt: String
    let profile: LicenseProfile

    private enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case accessExpiresAt = "access_expires_at"
        case profile
    }
}

struct PendingActivation: Codable, Equatable {
    let activationID: String
    let challengeID: String
    let challenge: String
    let expiresAt: String?
    let licenseKey: String?

    private enum CodingKeys: String, CodingKey {
        case activationID = "activation_id"
        case legacySessionID = "session_id"
        case challengeID = "challenge_id"
        case challenge
        case expiresAt = "expires_at"
        case licenseKey = "license_key"
    }

    init(activationID: String, challengeID: String, challenge: String, expiresAt: String?, licenseKey: String?) {
        self.activationID = activationID
        self.challengeID = challengeID
        self.challenge = challenge
        self.expiresAt = expiresAt
        self.licenseKey = licenseKey
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        activationID = try c.decodeIfPresent(String.self, forKey: .activationID)
            ?? c.decode(String.self, forKey: .legacySessionID)
        challengeID = try c.decode(String.self, forKey: .challengeID)
        challenge = try c.decode(String.self, forKey: .challenge)
        expiresAt = try c.decodeIfPresent(String.self, forKey: .expiresAt)
        licenseKey = try c.decodeIfPresent(String.self, forKey: .licenseKey)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(activationID, forKey: .activationID)
        try c.encode(challengeID, forKey: .challengeID)
        try c.encode(challenge, forKey: .challenge)
        try c.encodeIfPresent(expiresAt, forKey: .expiresAt)
        try c.encodeIfPresent(licenseKey, forKey: .licenseKey)
    }
}

struct ActivationStartRequest: Encodable {
    let licenseKey: String
    let publicKey: String
    let deviceHWID: String
    let deviceModel: String
    let osVersion: String

    private enum CodingKeys: String, CodingKey {
        case licenseKey = "license_key"
        case publicKey = "public_key"
        case deviceHWID = "device_hwid"
        case deviceModel = "device_model"
        case osVersion = "os_version"
    }
}

struct ActivationStatusRequest: Encodable {
    let activationID: String
    let proofSignature: String

    private enum CodingKeys: String, CodingKey {
        case activationID = "activation_id"
        case proofSignature = "proof_signature"
    }
}

struct ActivationStatusResponse: Decodable {
    let status: String
    let accessToken: String?
    let refreshToken: String?

    private enum CodingKeys: String, CodingKey {
        case status
        case accessToken = "access_token"
        case legacyToken = "token"
        case refreshToken = "refresh_token"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        status = try c.decode(String.self, forKey: .status)
        accessToken = try c.decodeIfPresent(String.self, forKey: .accessToken)
            ?? c.decodeIfPresent(String.self, forKey: .legacyToken)
        refreshToken = try c.decodeIfPresent(String.self, forKey: .refreshToken)
    }
}

struct ProofChallenge: Decodable {
    let challengeID: String
    let challenge: String

    private enum CodingKeys: String, CodingKey {
        case challengeID = "challenge_id"
        case challenge
    }
}

struct ChallengeRequest: Encodable {
    let installationID: String
    let credentialType: String

    private enum CodingKeys: String, CodingKey {
        case installationID = "installation_id"
        case credentialType = "credential_type"
    }
}

struct ProofRequest: Encodable {
    let installationID: String
    let challengeID: String
    let proofSignature: String
    let proofSignatureFormat = "ecdsa-p256-sha256-der-base64"

    private enum CodingKeys: String, CodingKey {
        case installationID = "installation_id"
        case challengeID = "challenge_id"
        case proofSignature = "proof_signature"
        case proofSignatureFormat = "proof_signature_format"
    }
}

struct SignedManifestEnvelope: Decodable {
    let manifestBase64: String
    let signature: String
    let games: [ContentGameDescriptor]?

    private enum CodingKeys: String, CodingKey {
        case manifestBase64 = "manifest_base64"
        case signature
        case games
    }
}

struct ContentGameDescriptor: Codable, Identifiable, Equatable, Hashable {
    let name: String
    let bundleID: String
    let icon: String

    var id: String { bundleID }

    var slug: String {
        switch bundleID {
        case "com.dts.freefireth": return "free-fire"
        case "com.dts.freefiremax": return "free-fire-max"
        default: return bundleID
        }
    }

    static let defaults = [
        ContentGameDescriptor(name: "Free Fire", bundleID: "com.dts.freefireth", icon: ""),
        ContentGameDescriptor(name: "Free Fire MAX", bundleID: "com.dts.freefiremax", icon: ""),
        ContentGameDescriptor(name: "Free Fire India", bundleID: "com.dts.freefireindia", icon: ""),
        ContentGameDescriptor(name: "PUBG Mobile", bundleID: "com.tencent.ig", icon: ""),
        ContentGameDescriptor(name: "PUBG Mobile India", bundleID: "com.pubg.imobile", icon: ""),
    ]

    private enum CodingKeys: String, CodingKey {
        case name
        case bundleID = "bundleId"
        case icon
    }
}

struct ContentReleaseManifest: Codable, Identifiable, Equatable {
    let product: String
    let releaseID: String
    let version: String
    let name: String?
    let description: String?
    let required: Bool
    let packages: [ContentPackageDescriptor]

    var id: String { releaseID }

    private enum CodingKeys: String, CodingKey {
        case product
        case releaseID = "release_id"
        case version
        case name
        case description
        case required
        case packages
    }
}

struct ContentPackageDescriptor: Codable, Equatable {
    let identifier: String
    let fileName: String
    let name: String?
    let description: String?
    let icon: String?
    let game: String?
    let sort: Int?
    let url: String
    let sha256: String
    let size: Int?

    private enum CodingKeys: String, CodingKey {
        case identifier
        case fileName = "file_name"
        case name
        case description
        case icon
        case game
        case sort
        case url
        case sha256
        case size
    }
}

enum LicenseClientError: LocalizedError, Equatable {
    case unconfigured(String)
    case invalidResponse
    case unauthorized
    case server(String)
    case transport(String)
    case keychain
    case identityUnavailable
    case invalidChallenge
    case activationPending
    case manifestInvalid
    case packageInvalid(String)

    var errorDescription: String? {
        switch self {
        case .unconfigured(let message): return message
        case .invalidResponse: return "The licensing server returned an invalid response."
        case .unauthorized: return "This license session is no longer authorized."
        case .server(let message): return message
        case .transport(let message): return "Could not reach the licensing server: \(message)"
        case .keychain: return "Secure storage is unavailable."
        case .identityUnavailable: return "Your saved device identity is unavailable. Unlock this device and retry. If you changed signing certificates, use the original signing identity or contact support."
        case .invalidChallenge: return "The server proof challenge was invalid."
        case .activationPending: return "Activation did not complete. Try again."
        case .manifestInvalid: return "The content update signature is invalid."
        case .packageInvalid: return "The downloaded package is invalid."
        }
    }
}

extension Bundle {
    var clientAppVersion: String {
        object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    var clientAppBuild: String {
        object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
    }
}

extension LicenseProfile {
    var expiryText: String {
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let precise = parser.date(from: expiresAt)
        parser.formatOptions = [.withInternetDateTime]
        guard let date = precise ?? parser.date(from: expiresAt) else { return expiresAt }
        return date.formatted(date: .long, time: .shortened)
    }
}


struct PublicPatchOptionsResponse: Decodable {
    let success: Bool
    let downloadURLExpiresIn: Int?
    let categories: [PublicPatchCategory]

    private enum CodingKeys: String, CodingKey {
        case success
        case downloadURLExpiresIn = "download_url_expires_in"
        case categories
    }
}

struct PublicPatchCategory: Decodable, Identifiable {
    let category: String
    let name: String
    let options: [PublicPatchOption]
    let subcategories: [PublicPatchSubcategory]

    var id: String { category }

    private enum CodingKeys: String, CodingKey {
        case category
        case name
        case options
        case subcategories
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        category = try container.decode(String.self, forKey: .category)
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? category
        options = try container.decodeIfPresent([PublicPatchOption].self, forKey: .options) ?? []
        subcategories = try container.decodeIfPresent([PublicPatchSubcategory].self, forKey: .subcategories) ?? []
    }

    var allOptions: [PublicPatchOption] {
        options + subcategories.flatMap(\.allOptions)
    }
}

struct PublicPatchSubcategory: Decodable, Identifiable {
    let category: String
    let name: String
    let options: [PublicPatchOption]
    let subcategories: [PublicPatchSubcategory]

    var id: String { category }

    private enum CodingKeys: String, CodingKey {
        case category
        case name
        case options
        case subcategories
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        category = try container.decode(String.self, forKey: .category)
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? category
        options = try container.decodeIfPresent([PublicPatchOption].self, forKey: .options) ?? []
        subcategories = try container.decodeIfPresent([PublicPatchSubcategory].self, forKey: .subcategories) ?? []
    }

    var allOptions: [PublicPatchOption] {
        options + subcategories.flatMap(\.allOptions)
    }
}

struct PublicPatchOption: Decodable, Identifiable {
    let id: String
    let category: String
    let name: String
    let available: Bool
    let hasFile: Bool
    let downloadURL: String
    let description: String?
    let icon: String?
    let passwordRequired: Bool
    let locked: Bool
    let sort: Int?

    private enum CodingKeys: String, CodingKey {
        case id, category, name, available
        case hasFile = "has_file"
        case downloadURL = "download_url"
        case description, icon
        case passwordRequired = "password_required"
        case locked, sort
    }
}
