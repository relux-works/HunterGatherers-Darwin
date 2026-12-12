import Foundation

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

public struct TableAddress: Codable, Hashable, Sendable {
    public let url: URL

    public init(_ raw: String) throws {
        guard var parts = URLComponents(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
            let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
            parts.scheme?.lowercased() == "https"
                || (parts.scheme?.lowercased() == "http"
                    && ["localhost", "127.0.0.1", "[::1]", "::1"].contains(host.lowercased()))
        else { throw TableRoomError.endpoint }
        parts.query = nil
        parts.fragment = nil
        if parts.path.hasSuffix("/index.html") { parts.path.removeLast("index.html".count) }
        if !parts.path.hasSuffix("/") { parts.path += "/" }
        guard let url = parts.url else { throw TableRoomError.endpoint }
        self.url = url
    }

    public init(from decoder: Decoder) throws {
        try self.init(decoder.singleValueContainer().decode(String.self))
    }
    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(url.absoluteString)
    }

    public static func code(_ raw: String) throws -> String {
        let code = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard code.utf8.count == 6, code.utf8.allSatisfy({ (65...90).contains($0) || (50...57).contains($0) })
        else {
            throw TableRoomError.roomCode
        }
        return code
    }

    public func invitation(_ raw: String) throws -> URL {
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        parts.queryItems = [URLQueryItem(name: "room", value: try Self.code(raw))]
        guard let result = parts.url else { throw TableRoomError.endpoint }
        return result
    }

    /// Reading an invitation only populates setup. The player chooses whether to join.
    public static func parseInvitation(_ url: URL) throws -> (address: TableAddress, code: String) {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
            let code = parts.queryItems?.first(where: { $0.name == "room" })?.value
        else { throw TableRoomError.roomCode }
        if parts.scheme?.lowercased() == "tundraclans" {
            guard parts.host == "join", let server = parts.queryItems?.first(where: { $0.name == "server" })?.value
            else {
                throw TableRoomError.endpoint
            }
            return (try TableAddress(server), try Self.code(code))
        }
        return (try TableAddress(url.absoluteString), try Self.code(code))
    }
}

private final class OriginalOriginOnly: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

struct RoomEnvelope: Decodable, Sendable { let view: TableRoom }
struct ChatEnvelope: Decodable, Sendable { let chat: TableChatHistory }
struct ChatReceipt: Decodable, Sendable {
    let event: TableChatEvent
    let head: Int
}
struct VoiceEnvelope: Decodable, Sendable { let voice: TableVoiceGrant }
struct LeftEnvelope: Decodable, Sendable { let left: Bool }
struct CommandBody: Encodable, Sendable {
    let revision: Int
    let move: TableMove?
}
struct AdmissionBody: Codable, Equatable, Sendable {
    let name: String
    let mode: TableRules?
}
struct VersionBody: Encodable, Sendable { let version = 1 }
struct EmptyBody: Encodable, Sendable {}

public final class TableService: Sendable {
    private let session: URLSession
    public init() {
        let config = URLSessionConfiguration.ephemeral
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 28
        session = URLSession(configuration: config, delegate: OriginalOriginOnly(), delegateQueue: nil)
    }

    func request<Response: Decodable & Sendable, Body: Encodable & Sendable>(
        _ response: Response.Type, at endpoint: TableAddress, path: String, token: String,
        body: Body? = nil, query: [URLQueryItem] = []
    ) async throws -> Response {
        var components = URLComponents(
            url: endpoint.url.appendingPathComponent("api/v1/" + path), resolvingAgainstBaseURL: false)!
        components.queryItems = query.isEmpty ? nil : query
        guard let url = components.url else { throw TableRoomError.endpoint }
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        let (data, reply) = try await session.data(for: request)
        guard let http = reply as? HTTPURLResponse else { throw TableRoomError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            let message =
                (try? JSONDecoder().decode([String: String].self, from: data)["error"]) ?? "Server request failed."
            throw TableRoomError.server(http.statusCode, String(message.prefix(220)))
        }
        return try JSONDecoder().decode(response, from: data)
    }
}
