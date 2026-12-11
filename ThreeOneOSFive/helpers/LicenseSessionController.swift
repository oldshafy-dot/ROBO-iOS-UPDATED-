import Combine
import Foundation
import UIKit

enum LicenseGateState: Equatable {
    case loading
    case unconfigured(String)
    case signedOut
    case authenticated
    case blocked(String)
}

private struct ShafayVerifyResponse: Decodable {
    let success: Bool
    let status: String?
    let expiresAt: String?
    let deviceID: String?
    let devicesLinked: Int?
    let maxDevices: Int?
    let error: String?
    let message: String?

    private enum CodingKeys: String, CodingKey {
        case success, status
        case expiresAt = "expires_at"
        case deviceID = "device_id"
        case devicesLinked = "devices_linked"
        case maxDevices = "max_devices"
        case error, message
    }
}

private struct StoredShafayLicense: Codable {
    let key: String
    let expiresAt: String
    let deviceID: String
    let accessToken: String
    let leaseExpiresAt: String
}

@MainActor
final class LicenseSessionController: ObservableObject {
    @Published private(set) var state: LicenseGateState = .loading
    @Published private(set) var profile: LicenseProfile?
    @Published private(set) var displayLicenseKey: String?
    @Published private(set) var isWorking = false
    @Published private(set) var workspaceUnlocked = false
    @Published private(set) var authorityRevision = 0
    @Published var errorMessage: String?

    private let apiBaseURL = URL(string: "https://api.shafaydash.app/api/apps/ROBO")!
    private var activationStartURL: URL { apiBaseURL.appendingPathComponent("activation/start") }
    private var activationStatusURL: URL { apiBaseURL.appendingPathComponent("activation/status") }
    private var noticeURL: URL { apiBaseURL.appendingPathComponent("notice") }
    private let storageKey = "robo.shafay.keyauth.v1"
    private var stored: StoredShafayLicense?
    private var started = false

    var hasLiveAuthority: Bool {
        guard case .authenticated = state,
              let stored,
              !stored.accessToken.isEmpty,
              let expiry = Self.parseDate(stored.expiresAt) else {
            return false
        }
        return expiry > Date()
    }

    var serverBaseURL: URL? {
        apiBaseURL
    }

    var manifestPublicKey: Data? { nil }

    func startIfNeeded() async {
        guard !started else { return }
        started = true
        state = .loading

        guard let saved = loadStoredLicense() else {
            state = .signedOut
            return
        }

        stored = saved
        displayLicenseKey = saved.key
        profile = Self.makeProfile(saved)
        await verifySavedLicense(saved)
    }

    func beginActivation(licenseKey: String) async {
        guard !isWorking else { return }

        let key = licenseKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            errorMessage = "Invalid License"
            return
        }

        isWorking = true
        errorMessage = nil
        defer { isWorking = false }

        do {
            let identity = DeviceStamp()
            let deviceID = try identity.installationID()
            let deviceHWID = DeviceHWID.value
            let deviceModel = UIDevice.current.model
            let osVersion = UIDevice.current.systemVersion
            let publicKey = try identity.publicKeyBase64()

            var startRequest = URLRequest(url: activationStartURL)
            startRequest.httpMethod = "POST"
            startRequest.timeoutInterval = 20
            startRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
            startRequest.setValue("application/json", forHTTPHeaderField: "Accept")
            startRequest.setValue("robo", forHTTPHeaderField: "x-vita-product")
            startRequest.httpBody = try JSONSerialization.data(withJSONObject: [
                "license_key": key,
                "device_hwid": deviceHWID,
                "device_model": deviceModel,
                "os_version": osVersion,
                "public_key": publicKey,
                "public_key_format": "p256-x963-base64"
            ])

            let (startData, startResponse) = try await URLSession.shared.data(for: startRequest)
            guard let startHTTP = startResponse as? HTTPURLResponse,
                  (200..<300).contains(startHTTP.statusCode) else {
                throw LicenseClientError.server("Activation start failed.")
            }

            struct StartResponse: Decodable {
                let sessionID: String
                let challenge: String
                let expiresAt: String
                let durationSeconds: Int

                enum CodingKeys: String, CodingKey {
                    case sessionID = "session_id"
                    case challenge
                    case expiresAt = "expires_at"
                    case durationSeconds = "duration_seconds"
                }
            }

            let started = try JSONDecoder().decode(StartResponse.self, from: startData)
            let challengeData = Data(base64Encoded: started.challenge) ?? Data(started.challenge.utf8)
            let signature = try identity.sign(message: challengeData)

            var statusRequest = URLRequest(url: activationStatusURL)
            statusRequest.httpMethod = "POST"
            statusRequest.timeoutInterval = 20
            statusRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
            statusRequest.setValue("application/json", forHTTPHeaderField: "Accept")
            statusRequest.setValue("robo", forHTTPHeaderField: "x-vita-product")
            statusRequest.httpBody = try JSONSerialization.data(withJSONObject: [
                "session_id": started.sessionID,
                "proof_signature": signature,
                "signature_format": "der"
            ])

            let (statusData, statusResponse) = try await URLSession.shared.data(for: statusRequest)
            guard let statusHTTP = statusResponse as? HTTPURLResponse,
                  (200..<300).contains(statusHTTP.statusCode) else {
                throw LicenseClientError.server("License verification failed.")
            }

            struct StatusResponse: Decodable {
                let ok: Bool
                let status: String
                let accessToken: String
                let leaseExpiresAt: String
                let licenseExpiresAt: String

                enum CodingKeys: String, CodingKey {
                    case ok, status
                    case accessToken = "access_token"
                    case leaseExpiresAt = "lease_expires_at"
                    case licenseExpiresAt = "license_expires_at"
                }
            }

            let verified = try JSONDecoder().decode(StatusResponse.self, from: statusData)
            guard verified.ok, verified.status.uppercased() == "ACTIVE" else {
                throw LicenseClientError.server("License is not active.")
            }

            let saved = StoredShafayLicense(
                key: key,
                expiresAt: verified.licenseExpiresAt,
                deviceID: deviceID,
                accessToken: verified.accessToken,
                leaseExpiresAt: verified.leaseExpiresAt
            )
            saveStoredLicense(saved)
            stored = saved
            displayLicenseKey = key
            profile = Self.makeProfile(saved)
            state = .authenticated
            workspaceUnlocked = true
            authorityRevision += 1
            errorMessage = nil
        } catch {
            state = .signedOut
            workspaceUnlocked = false
            errorMessage = Self.friendlyLicenseMessage(error.localizedDescription)
        }
    }

    func sceneBecameActive() async {
        guard let stored else { return }
        await verifySavedLicense(stored)
    }

    func renewAuthorityIfNeeded() async {
        guard let stored else { return }
        guard let expiry = Self.parseDate(stored.expiresAt), expiry > Date() else {
            logout()
            errorMessage = "License expired."
            return
        }
        if state != .authenticated {
            await verifySavedLicense(stored)
        }
    }

    func requireOperationLease() async throws {
        guard hasLiveAuthority else {
            throw LicenseClientError.unauthorized
        }
    }

    func authorizedAccessToken() async throws -> String {
        guard hasLiveAuthority else {
            throw LicenseClientError.unauthorized
        }
        guard let token = stored?.accessToken, !token.isEmpty else {
            throw LicenseClientError.unauthorized
        }
        return token
    }

    func loginNotice() async -> (message: String, url: URL)? {
        do {
            var request = URLRequest(url: noticeURL)
            request.httpMethod = "GET"
            request.timeoutInterval = 12
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.setValue("robo", forHTTPHeaderField: "x-vita-product")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode) else {
                return nil
            }
            struct Notice: Decodable {
                let enabled: Bool
                let message: String
                let url: String
            }
            let notice = try JSONDecoder().decode(Notice.self, from: data)
            guard notice.enabled, let url = URL(string: notice.url) else { return nil }
            return (notice.message, url)
        } catch {
            return nil
        }
    }

    func retrySession() async {
        guard let stored else {
            started = false
            await startIfNeeded()
            return
        }
        await verifySavedLicense(stored)
    }

    func logout() {
        UserDefaults.standard.removeObject(forKey: storageKey)
        stored = nil
        profile = nil
        displayLicenseKey = nil
        workspaceUnlocked = false
        authorityRevision += 1
        errorMessage = nil
        state = .signedOut
    }

    func fetchLatestManifest() async throws -> SignedManifestEnvelope? {
        nil
    }

    func downloadContentPackage(at url: URL) async throws -> Data {
        guard hasLiveAuthority, let accessToken = stored?.accessToken else {
            throw LicenseClientError.unauthorized
        }
        guard url.scheme?.lowercased() == "https",
              url.host?.lowercased() == apiBaseURL.host?.lowercased() else {
            throw LicenseClientError.packageInvalid(url.lastPathComponent)
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 90
        request.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("robo", forHTTPHeaderField: "x-vita-product")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else {
            throw LicenseClientError.server("Patch download failed.")
        }
        guard data.count <= 32 * 1024 * 1024 else {
            throw LicenseClientError.packageInvalid(url.lastPathComponent)
        }
        return data
    }

    func downloadRemotePatch(at url: URL) async throws -> Data {
        try await downloadContentPackage(at: url)
    }

    func authorizeWrite(
        packageID: UUID,
        packageData: Data,
        apply: Bool
    ) async throws {
        _ = packageID
        _ = packageData
        _ = apply
        guard hasLiveAuthority else {
            throw LicenseClientError.unauthorized
        }
    }

    private func verifySavedLicense(_ saved: StoredShafayLicense) async {
        do {
            let identity = DeviceStamp()
            let deviceID = try identity.installationID()
            let deviceHWID = DeviceHWID.value
            let deviceModel = UIDevice.current.model
            let osVersion = UIDevice.current.systemVersion
            let publicKey = try identity.publicKeyBase64()

            var startRequest = URLRequest(url: activationStartURL)
            startRequest.httpMethod = "POST"
            startRequest.timeoutInterval = 20
            startRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
            startRequest.setValue("application/json", forHTTPHeaderField: "Accept")
            startRequest.setValue("robo", forHTTPHeaderField: "x-vita-product")
            startRequest.httpBody = try JSONSerialization.data(withJSONObject: [
                "license_key": saved.key,
                "device_hwid": deviceHWID,
                "device_model": deviceModel,
                "os_version": osVersion,
                "public_key": publicKey,
                "public_key_format": "p256-x963-base64"
            ])

            let (startData, startResponse) = try await URLSession.shared.data(for: startRequest)
            guard let startHTTP = startResponse as? HTTPURLResponse,
                  (200..<300).contains(startHTTP.statusCode) else {
                throw LicenseClientError.unauthorized
            }

            struct StartResponse: Decodable {
                let sessionID: String
                let challenge: String
                enum CodingKeys: String, CodingKey {
                    case sessionID = "session_id"
                    case challenge
                }
            }
            let started = try JSONDecoder().decode(StartResponse.self, from: startData)
            let challengeData = Data(base64Encoded: started.challenge) ?? Data(started.challenge.utf8)
            let signature = try identity.sign(message: challengeData)

            var statusRequest = URLRequest(url: activationStatusURL)
            statusRequest.httpMethod = "POST"
            statusRequest.timeoutInterval = 20
            statusRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
            statusRequest.setValue("application/json", forHTTPHeaderField: "Accept")
            statusRequest.setValue("robo", forHTTPHeaderField: "x-vita-product")
            statusRequest.httpBody = try JSONSerialization.data(withJSONObject: [
                "session_id": started.sessionID,
                "proof_signature": signature,
                "signature_format": "der"
            ])

            let (statusData, statusResponse) = try await URLSession.shared.data(for: statusRequest)
            guard let statusHTTP = statusResponse as? HTTPURLResponse,
                  (200..<300).contains(statusHTTP.statusCode) else {
                throw LicenseClientError.unauthorized
            }

            struct StatusResponse: Decodable {
                let ok: Bool
                let status: String
                let accessToken: String
                let leaseExpiresAt: String
                let licenseExpiresAt: String
                enum CodingKeys: String, CodingKey {
                    case ok, status
                    case accessToken = "access_token"
                    case leaseExpiresAt = "lease_expires_at"
                    case licenseExpiresAt = "license_expires_at"
                }
            }
            let verified = try JSONDecoder().decode(StatusResponse.self, from: statusData)
            guard verified.ok, verified.status.uppercased() == "ACTIVE" else {
                throw LicenseClientError.unauthorized
            }

            let refreshed = StoredShafayLicense(
                key: saved.key,
                expiresAt: verified.licenseExpiresAt,
                deviceID: deviceID,
                accessToken: verified.accessToken,
                leaseExpiresAt: verified.leaseExpiresAt
            )
            saveStoredLicense(refreshed)
            stored = refreshed
            profile = Self.makeProfile(refreshed)
            displayLicenseKey = refreshed.key
            state = .authenticated
            workspaceUnlocked = true
            authorityRevision += 1
            errorMessage = nil
        } catch {
            workspaceUnlocked = false
            if case LicenseClientError.unauthorized = error {
                state = .signedOut
                errorMessage = "License is not active."
            } else {
                state = .blocked(error.localizedDescription)
                errorMessage = error.localizedDescription
            }
        }
    }

    private func loadStoredLicense() -> StoredShafayLicense? {
        guard let data = UserDefaults.standard.data(forKey: storageKey) else {
            return nil
        }
        return try? JSONDecoder().decode(StoredShafayLicense.self, from: data)
    }

    private func saveStoredLicense(_ value: StoredShafayLicense) {
        if let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }

    private static func makeProfile(_ value: StoredShafayLicense) -> LicenseProfile {
        LicenseProfile(
            licenseID: "shafay-\\(CatalogTrust.sha256Hex(Data(value.key.utf8)).prefix(16))",
            maskedKey: mask(value.key),
            expiresAt: value.expiresAt,
            registeredDevice: value.deviceID,
            udid: value.deviceID
        )
    }

    private static func mask(_ key: String) -> String {
        guard key.count > 8 else { return key }
        return String(key.prefix(4)) + String(repeating: "•", count: max(2, key.count - 8)) + String(key.suffix(4))
    }

    private static func parseDate(_ value: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: value) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: value)
    }

    private static func friendlyLicenseMessage(_ raw: String) -> String {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return "Invalid License" }
        return text
    }
}
