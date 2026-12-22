import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum SyncTransportError: Error, Equatable, Sendable {
    case invalidURL(String)
    case networkUnavailable(String)
    case unauthorized(String)
    case clientError(statusCode: Int, code: String?, message: String, details: [String: String] = [:])
    case serverError(statusCode: Int, message: String)
    case decodingError(String)
}

public protocol SyncTransport: Sendable {
    func ping(baseURL: URL, token: String) async throws -> PingResponseDTO
    func sync(baseURL: URL, token: String, request: SyncRequestDTO) async throws -> SyncResponseDTO
}

public struct URLSessionSyncTransport: SyncTransport {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func ping(baseURL: URL, token: String) async throws -> PingResponseDTO {
        let url = baseURL.appendingPathComponent("api/v1/ping")
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "GET"
        urlRequest.timeoutInterval = 12
        urlRequest.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        urlRequest.setValue("application/json", forHTTPHeaderField: "Accept")
        return try await execute(urlRequest, responseType: PingResponseDTO.self)
    }

    public func sync(baseURL: URL, token: String, request: SyncRequestDTO) async throws -> SyncResponseDTO {
        let url = baseURL.appendingPathComponent("api/v1/sync")
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = "POST"
        urlRequest.timeoutInterval = 20
        urlRequest.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.setValue("application/json", forHTTPHeaderField: "Accept")
        urlRequest.httpBody = try JSONEncoder().encode(request)
        return try await execute(urlRequest, responseType: SyncResponseDTO.self)
    }

    private func execute<T: Decodable>(_ request: URLRequest, responseType: T.Type) async throws -> T {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw SyncTransportError.networkUnavailable(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw SyncTransportError.networkUnavailable("Non-HTTP response received")
        }

        switch http.statusCode {
        case 200...299:
            do {
                return try JSONDecoder().decode(T.self, from: data)
            } catch {
                throw SyncTransportError.decodingError(error.localizedDescription)
            }
        case 401:
            let msg = parseErrorMessage(from: data)?.message ?? "Unauthorized"
            throw SyncTransportError.unauthorized(msg)
        case 400...499:
            let parsed = parseErrorMessage(from: data)
            throw SyncTransportError.clientError(
                statusCode: http.statusCode,
                code: parsed?.code,
                message: parsed?.message ?? "Client error HTTP \(http.statusCode)",
                details: parsed?.details ?? [:]
            )
        default:
            let msg = parseErrorMessage(from: data)?.message ?? "Server error HTTP \(http.statusCode)"
            throw SyncTransportError.serverError(statusCode: http.statusCode, message: msg)
        }
    }

    private func parseErrorMessage(from data: Data) -> (code: String?, message: String, details: [String: String])? {
        guard let decoded = try? JSONDecoder().decode(ApiErrorResponseDTO.self, from: data) else {
            return nil
        }
        return (decoded.error.code, decoded.error.message, decoded.error.details ?? [:])
    }
}
