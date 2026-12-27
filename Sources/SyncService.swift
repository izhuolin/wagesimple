import Foundation

/// Appwrite 云端同步：账号（邮箱+密码）与数据行（TablesDB）。
/// 数据以整包 JSON 字符串存一行，ownerId = 用户 $id，行级权限只给本人。
enum AppwriteSync {
    static let endpoint = "https://YOUR-APPWRITE-ENDPOINT/v1"
    static let projectId = "YOUR_PROJECT_ID"
    static let databaseId = "YOUR_DATABASE_ID"
    static let tableId = "YOUR_TABLE_ID"

    // MARK: 会话（存 UserDefaults）

    private static let kSecret = "aw_sessionSecret"
    private static let kUserId = "aw_userId"

    static var sessionSecret: String? {
        get { UserDefaults.standard.string(forKey: kSecret) }
        set { UserDefaults.standard.set(newValue, forKey: kSecret) }
    }
    static var userId: String? {
        get { UserDefaults.standard.string(forKey: kUserId) }
        set { UserDefaults.standard.set(newValue, forKey: kUserId) }
    }
    static var isLoggedIn: Bool { sessionSecret != nil && userId != nil }

    static func clearSession() {
        UserDefaults.standard.removeObject(forKey: kSecret)
        UserDefaults.standard.removeObject(forKey: kUserId)
    }

    // MARK: 基础请求

    struct SyncFailure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private static func request(_ path: String, method: String = "GET",
                                body: [String: Any]? = nil,
                                useSession: Bool = true) async throws -> [String: Any] {
        guard let url = URL(string: endpoint + path) else {
            throw SyncFailure(message: "接口地址无效")
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 30
        req.setValue(projectId, forHTTPHeaderField: "X-Appwrite-Project")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if useSession, let secret = sessionSecret {
            req.setValue(secret, forHTTPHeaderField: "X-Appwrite-Session")
        }
        if let body {
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        if code >= 400 {
            let msg = (json["message"] as? String) ?? "服务器返回 \(code)"
            throw SyncFailure(message: msg)
        }
        return json
    }

    // MARK: 账号

    /// 注册：建账号后直接登录，返回邮箱
    static func signUp(email: String, password: String) async throws {
        _ = try await request("/account", method: "POST", body: [
            "userId": "unique()",
            "email": email,
            "password": password,
            "name": String(email.split(separator: "@").first ?? "user")
        ], useSession: false)
        try await signIn(email: email, password: password)
    }

    static func signIn(email: String, password: String) async throws {
        // Appwrite 对 REST 登录不把 secret 放正文，而是通过 a_session Cookie 下发；
        // 之后用该 Cookie 值作 X-Appwrite-Session 头即可（已实测通）。
        guard let url = URL(string: endpoint + "/account/sessions/email") else {
            throw SyncFailure(message: "接口地址无效")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 30
        req.setValue(projectId, forHTTPHeaderField: "X-Appwrite-Project")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "email": email, "password": password
        ])
        let (data, resp) = try await URLSession.shared.data(for: req)
        let http = resp as? HTTPURLResponse
        let code = http?.statusCode ?? 0
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        if code >= 400 {
            let msg = (json["message"] as? String) ?? "服务器返回 \(code)"
            throw SyncFailure(message: msg)
        }
        guard let uid = json["userId"] as? String else {
            throw SyncFailure(message: "登录响应异常，请重试")
        }
        var secret = (json["secret"] as? String) ?? ""
        if secret.isEmpty, let http, let fields = http.allHeaderFields as? [String: String] {
            let cookies = HTTPCookie.cookies(withResponseHeaderFields: fields, for: url)
            if let c = cookies.first(where: { $0.name.hasPrefix("a_session") }) {
                secret = c.value
            }
        }
        guard !secret.isEmpty else {
            throw SyncFailure(message: "未拿到会话凭据，请重试")
        }
        sessionSecret = secret
        userId = uid
    }

    static func signOut() async {
        _ = try? await request("/account/sessions/current", method: "DELETE")
        clearSession()
    }

    // MARK: 数据行

    struct CloudRow {
        let rowId: String
        let payload: String
        let updatedAtMs: Int64
    }

    static func fetchMyRow() async throws -> CloudRow? {
        guard let uid = userId else { throw SyncFailure(message: "未登录") }
        let query: [String: Any] = ["method": "equal", "attribute": "ownerId", "values": [uid]]
        let queryData = try JSONSerialization.data(withJSONObject: query)
        let queryText = String(data: queryData, encoding: .utf8) ?? "{}"
        var comps = URLComponents()
        comps.queryItems = [URLQueryItem(name: "queries[]", value: queryText)]
        let qs = comps.percentEncodedQuery ?? ""
        let path = "/tablesdb/\(databaseId)/tables/\(tableId)/rows?\(qs)"
        let res = try await request(path)
        let rows = (res["rows"] as? [[String: Any]]) ?? []
        guard let row = rows.first else { return nil }
        return CloudRow(
            rowId: (row["$id"] as? String) ?? "",
            payload: (row["payload"] as? String) ?? "",
            updatedAtMs: int64Value(row["updatedAtMs"])
        )
    }

    static func createRow(payload: String, updatedAtMs: Int64) async throws {
        guard let uid = userId else { throw SyncFailure(message: "未登录") }
        let perms = [
            "read(\"user:\(uid)\")",
            "update(\"user:\(uid)\")",
            "delete(\"user:\(uid)\")"
        ]
        _ = try await request("/tablesdb/\(databaseId)/tables/\(tableId)/rows", method: "POST", body: [
            "rowId": "unique()",
            "data": ["payload": payload, "updatedAtMs": updatedAtMs, "ownerId": uid],
            "permissions": perms
        ])
    }

    static func updateRow(_ rowId: String, payload: String, updatedAtMs: Int64) async throws {
        _ = try await request("/tablesdb/\(databaseId)/tables/\(tableId)/rows/\(rowId)", method: "PATCH", body: [
            "data": ["payload": payload, "updatedAtMs": updatedAtMs]
        ])
    }

    private static func int64Value(_ v: Any?) -> Int64 {
        if let n = v as? NSNumber { return n.int64Value }
        if let s = v as? String { return Int64(s) ?? 0 }
        return 0
    }
}
