
import Foundation
import Combine
import Security
import CryptoKit

@MainActor
final class LicenseManager: ObservableObject {

    @Published private(set) var isAuthorized = false
    @Published private(set) var busy = false
    @Published private(set) var message = ""
    @Published private(set) var status = "Chưa kích hoạt"

    private let api = "https://p.dquocthien001.workers.dev"
    private let serverPublicKey = "BPhL4CbnjDY1OxgZkSLiJJHtajAs2CnmEPlqpiV323A="

    private var expiryTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?

    private struct Challenge: Decodable {
        let nonce: String
    }

    private struct Envelope: Decodable {
        let payload: String
        let signature: String
    }

    private struct Session: Decodable {
        let nonce: String
        let device: String
        let keyHash: String
        let issuedAt: Int64
        let expiresAt: Int64
        let licenseExpiresAt: Int64?
    }

    private enum Failure: Error {
        case invalid
        case expired
        case signature
        case server
    }

    // MARK: - Kích hoạt key

    func activate(key: String) async {

        guard !busy else { return }

        let cleanKey = key
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()

        guard !cleanKey.isEmpty else {
            message = "Vui lòng nhập key bản quyền."
            return
        }

        await request(cleanKey, path: "/activate")
    }

    // MARK: - Khôi phục bản quyền

    func restore() async {

        guard !busy else { return }

        if let key = SecureStore.get("phh.license") {
            await request(key, path: "/verify")
        } else {
            lock("Vui lòng kích hoạt bản quyền.")
        }
    }

    // MARK: - Đăng xuất

    func logout() {

        guard !busy else { return }

        stopTasks()

        isAuthorized = false
        status = "Chưa kích hoạt"
        message = ""

        if !SecureStore.remove("phh.license") {
            message = "Không thể xóa key đã lưu."
        }
    }

    // MARK: - Khóa ứng dụng

    private func lock(_ reason: String) {

        stopTasks()

        isAuthorized = false
        status = "Chưa kích hoạt"
        message = reason
    }

    private func stopTasks() {

        expiryTask?.cancel()
        refreshTask?.cancel()

        expiryTask = nil
        refreshTask = nil
    }

    // MARK: - Danh tính thiết bị

    private func identity() throws
        -> Curve25519.Signing.PrivateKey {

        if let stored = SecureStore.get("phh4.identity") {

            guard let data = Data(base64Encoded: stored) else {
                throw Failure.invalid
            }

            return try Curve25519.Signing.PrivateKey(
                rawRepresentation: data
            )
        }

        let key = Curve25519.Signing.PrivateKey()

        try SecureStore.set(
            key.rawRepresentation.base64EncodedString(),
            for: "phh4.identity"
        )

        return key
    }

    // MARK: - Kết nối Cloudflare

    private func post(
        _ path: String,
        _ body: [String: String]
    ) async throws -> Data {

        guard let url = URL(string: api + path),
              url.scheme == "https",
              !api.contains("REPLACE-WITH")
        else {
            throw Failure.invalid
        }

        var req = URLRequest(url: url)

        req.httpMethod = "POST"
        req.timeoutInterval = 12

        req.setValue(
            "application/json",
            forHTTPHeaderField: "Content-Type"
        )

        req.httpBody = try JSONEncoder().encode(body)

        let (data, response) =
            try await URLSession.shared.data(for: req)

        guard
            let http = response as? HTTPURLResponse,
            http.statusCode == 200
        else {
            throw Failure.server
        }

        return data
    }

    // MARK: - Xác thực bản quyền

    private func request(
        _ key: String,
        path: String
    ) async {

        guard !busy else { return }

        busy = true

        defer {
            busy = false
        }

        let startedAt = ProcessInfo.processInfo.systemUptime

        do {

            guard
                !api.contains("REPLACE-WITH"),
                let server = Data(
                    base64Encoded: serverPublicKey
                ),
                server.count == 32
            else {
                lock("Chưa cấu hình máy chủ xác thực.")
                return
            }

            let verifier =
                try Curve25519.Signing.PublicKey(
                    rawRepresentation: server
                )

            let device = try identity()

            let pub = device.publicKey
                .rawRepresentation
                .base64EncodedString()

            let challenge = try JSONDecoder().decode(
                Challenge.self,
                from: await post("/challenge", [:])
            )

            let proofData = Data(
                [
                    "PHH4",
                    path,
                    challenge.nonce,
                    key,
                    pub
                ]
                .joined(separator: "\n")
                .utf8
            )

            let proof = try device.signature(
                for: proofData
            )

            let envelope = try JSONDecoder().decode(
                Envelope.self,
                from: await post(
                    path,
                    [
                        "key": key,
                        "publicKey": pub,
                        "nonce": challenge.nonce,
                        "proof": proof.base64EncodedString()
                    ]
                )
            )

            try Task.checkCancellation()

            // Kiểm tra chữ ký máy chủ

            guard
                let payload = Data(
                    base64Encoded: envelope.payload
                ),
                let signature = Data(
                    base64Encoded: envelope.signature
                ),
                verifier.isValidSignature(
                    signature,
                    for: payload
                )
            else {
                throw Failure.signature
            }

            let session = try JSONDecoder().decode(
                Session.self,
                from: payload
            )

            let digest = SHA256.hash(
                data: Data(key.utf8)
            )
            .map {
                String(format: "%02x", $0)
            }
            .joined()

            // Kiểm tra phiên và thiết bị

            guard
                session.nonce == challenge.nonce,
                session.device == pub,
                session.keyHash == digest,
                session.issuedAt > 0,
                session.expiresAt > session.issuedAt
            else {
                throw Failure.invalid
            }

            let duration =
                session.expiresAt - session.issuedAt

            guard duration <= 90_000 else {
                throw Failure.invalid
            }

            var validDuration = duration

            // Kiểm tra thời hạn bản quyền

            if let end = session.licenseExpiresAt {

                guard end > session.issuedAt else {
                    throw Failure.expired
                }

                validDuration = min(
                    duration,
                    end - session.issuedAt
                )
            }

            let elapsed =
                ProcessInfo.processInfo.systemUptime
                - startedAt

            let remaining =
                Double(validDuration) / 1000 - elapsed

            guard remaining > 0 else {
                throw Failure.expired
            }

            // Lưu key vào Keychain

            try SecureStore.set(
                key,
                for: "phh.license"
            )

            stopTasks()

            isAuthorized = true
            message = ""

            if let end = session.licenseExpiresAt {

                let date = Date(
                    timeIntervalSince1970:
                        Double(end) / 1000
                )

                status = "Hết hạn: " + date.formatted(
                    date: .abbreviated,
                    time: .shortened
                )

            } else {

                status = "Đã kích hoạt · Vĩnh viễn"
            }

            scheduleSession(
                key: key,
                remaining: remaining
            )

        } catch Failure.expired {

            lock("Key bản quyền đã hết hạn.")

        } catch Failure.signature {

            lock("Chữ ký máy chủ không hợp lệ.")

        } catch is CancellationError {

            lock("Phiên xác thực đã bị hủy.")

        } catch {

            lock(
                "Xác thực thất bại. Kiểm tra key, máy chủ và kết nối."
            )
        }
    }

    // MARK: - Tự động gia hạn phiên

    private func scheduleSession(
        key: String,
        remaining: Double
    ) {

        let expiryDelay = UInt64(
            remaining * 1_000_000_000
        )

        // Xác thực lại trước khi hết phiên

        let refreshAfter = min(
            remaining * 0.5,
            30
        )

        let refreshDelay = UInt64(
            refreshAfter * 1_000_000_000
        )

        // Khóa khi phiên hết hạn

        expiryTask = Task { [weak self] in

            do {

                try await Task.sleep(
                    nanoseconds: expiryDelay
                )

                try Task.checkCancellation()

            } catch {
                return
            }

            guard let self = self else {
                return
            }

            self.lock(
                "Phiên đã hết hạn. Vui lòng xác thực lại."
            )
        }

        // Tự động kiểm tra lại bản quyền

        refreshTask = Task { [weak self] in

            do {

                try await Task.sleep(
                    nanoseconds: refreshDelay
                )

                try Task.checkCancellation()

            } catch {
                return
            }

            guard
                let self = self,
                self.isAuthorized
            else {
                return
            }

            await self.request(
                key,
                path: "/verify"
            )
        }
    }
}

// MARK: - Keychain Storage

private enum SecureStore {

    static func query(
        _ key: String
    ) -> [String: Any] {

        [
            kSecClass as String:
                kSecClassGenericPassword,

            kSecAttrService as String:
                "com.phhmod.edition",

            kSecAttrAccount as String:
                key
        ]
    }

    static func get(
        _ key: String
    ) -> String? {

        var q = query(key)

        q[kSecReturnData as String] = true

        q[kSecMatchLimit as String] =
            kSecMatchLimitOne

        var out: CFTypeRef?

        guard
            SecItemCopyMatching(
                q as CFDictionary,
                &out
            ) == errSecSuccess,

            let data = out as? Data
        else {
            return nil
        }

        return String(
            data: data,
            encoding: .utf8
        )
    }

    static func remove(
        _ key: String
    ) -> Bool {

        let result = SecItemDelete(
            query(key) as CFDictionary
        )

        return result == errSecSuccess
            || result == errSecItemNotFound
    }

    static func set(
        _ value: String,
        for key: String
    ) throws {

        let q = query(key)

        let data = Data(value.utf8)

        let status = SecItemUpdate(
            q as CFDictionary,
            [
                kSecValueData as String: data
            ] as CFDictionary
        )

        if status == errSecSuccess {
            return
        }

        guard status == errSecItemNotFound else {

            throw NSError(
                domain: NSOSStatusErrorDomain,
                code: Int(status)
            )
        }

        var add = q

        add[kSecValueData as String] = data

        add[kSecAttrAccessible as String] =
            kSecAttrAccessibleWhenUnlockedThisDeviceOnly

        let result = SecItemAdd(
            add as CFDictionary,
            nil
        )

        guard result == errSecSuccess else {

            throw NSError(
                domain: NSOSStatusErrorDomain,
                code: Int(result)
            )
        }
    }
}
