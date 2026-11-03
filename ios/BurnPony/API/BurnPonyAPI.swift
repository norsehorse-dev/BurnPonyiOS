//
//  BurnPonyAPI.swift
//  BurnPony
//
//  Thin async client for the BurnPony relay. Field names here are the wire
//  contract with server/public/api/index.php; both sides are covered by the
//  server test suite.
//

import Foundation

struct CreateNoteResponse: Decodable {
    let id: String
    let managementToken: String
    let expiresAt: String
    let availableAt: String?

    enum CodingKeys: String, CodingKey {
        case id
        case managementToken = "management_token"
        case expiresAt = "expires_at"
        case availableAt = "available_at"
    }
}

struct NoteStatusResponse: Decodable {
    let viewsAllowed: Int
    let viewsUsed: Int
    let receiptEnabled: Bool
    let burned: Bool
    let createdAt: String
    let expiresAt: String
    let burnedAt: String?
    let receipts: [String]

    enum CodingKeys: String, CodingKey {
        case viewsAllowed = "views_allowed"
        case viewsUsed = "views_used"
        case receiptEnabled = "receipt_enabled"
        case burned
        case createdAt = "created_at"
        case expiresAt = "expires_at"
        case burnedAt = "burned_at"
        case receipts
    }
}

enum BurnPonyAPIError: Error, LocalizedError {
    case badServerURL
    case rateLimited
    case noteTooLarge
    case notFound
    case serverError(Int)
    case network(Error)
    case badResponse

    var errorDescription: String? {
        switch self {
        case .badServerURL:
            return String(localized: "The server address in Settings is not a valid URL.")
        case .rateLimited:
            return String(localized: "Too many notes created recently. Wait a bit and try again.")
        case .noteTooLarge:
            return String(localized: "This note is too large for the server to accept.")
        case .notFound:
            return String(localized: "The note no longer exists on the server.")
        case .serverError(let code):
            return String(localized: "The server had a problem (HTTP \(code)). Try again.")
        case .network:
            return String(localized: "Could not reach the server. Check your connection.")
        case .badResponse:
            return String(localized: "The server sent an unexpected response.")
        }
    }
}

struct BurnPonyAPI {

    static let defaultBaseURL = "https://burnpony.app"

    let baseURL: String

    static func iso8601(_ s: String?) -> Date? {
        guard let s else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: s)
    }

    private func endpoint(_ path: String) throws -> URL {
        let trimmed = baseURL.hasSuffix("/") ? String(baseURL.dropLast()) : baseURL
        guard let url = URL(string: trimmed + "/api" + path), url.scheme == "https" || url.scheme == "http" else {
            throw BurnPonyAPIError.badServerURL
        }
        return url
    }

    private func perform(_ request: URLRequest) async throws -> (Data, Int) {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw BurnPonyAPIError.network(error)
        }
        guard let http = response as? HTTPURLResponse else {
            throw BurnPonyAPIError.badResponse
        }
        return (data, http.statusCode)
    }

    func createNote(envelope: NoteEnvelope, viewsAllowed: Int, expiresIn: Int, receiptEnabled: Bool, availableIn: Int? = nil) async throws -> CreateNoteResponse {
        let envelopeData = try JSONEncoder().encode(envelope)
        guard let envelopeString = String(data: envelopeData, encoding: .utf8) else {
            throw BurnPonyAPIError.badResponse
        }
        return try await createNote(ciphertext: envelopeString, viewsAllowed: viewsAllowed, expiresIn: expiresIn, receiptEnabled: receiptEnabled, availableIn: availableIn)
    }

    // Envelope v2 double-bottom notes use the slotted envelope (no server-visible
    // nonce). It is opaque to the server exactly like the v1 envelope.
    func createNote(slottedEnvelope: SlottedEnvelope, viewsAllowed: Int, expiresIn: Int, receiptEnabled: Bool, availableIn: Int? = nil) async throws -> CreateNoteResponse {
        let data = try JSONEncoder().encode(slottedEnvelope)
        guard let string = String(data: data, encoding: .utf8) else {
            throw BurnPonyAPIError.badResponse
        }
        return try await createNote(ciphertext: string, viewsAllowed: viewsAllowed, expiresIn: expiresIn, receiptEnabled: receiptEnabled, availableIn: availableIn)
    }

    // Shared POST path: the envelope is already serialized to its JSON string.
    func createNote(ciphertext: String, viewsAllowed: Int, expiresIn: Int, receiptEnabled: Bool, availableIn: Int? = nil) async throws -> CreateNoteResponse {
        var body: [String: Any] = [
            "ciphertext": ciphertext,
            "views_allowed": viewsAllowed,
            "expires_in": expiresIn,
            "receipt_enabled": receiptEnabled,
        ]
        if let availableIn {
            body["available_in"] = availableIn
        }
        var request = URLRequest(url: try endpoint("/notes"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, status) = try await perform(request)
        switch status {
        case 201:
            do {
                return try JSONDecoder().decode(CreateNoteResponse.self, from: data)
            } catch {
                throw BurnPonyAPIError.badResponse
            }
        case 413:
            throw BurnPonyAPIError.noteTooLarge
        case 429:
            throw BurnPonyAPIError.rateLimited
        default:
            throw BurnPonyAPIError.serverError(status)
        }
    }

    func noteStatus(id: String, managementToken: String) async throws -> NoteStatusResponse {
        var request = URLRequest(url: try endpoint("/notes/\(id)/status"))
        request.setValue(managementToken, forHTTPHeaderField: "X-Management-Token")
        let (data, status) = try await perform(request)
        switch status {
        case 200:
            do {
                return try JSONDecoder().decode(NoteStatusResponse.self, from: data)
            } catch {
                throw BurnPonyAPIError.badResponse
            }
        case 404:
            throw BurnPonyAPIError.notFound
        default:
            throw BurnPonyAPIError.serverError(status)
        }
    }

    func updateExpiry(id: String, managementToken: String, expiresIn: Int) async throws -> Date {
        var request = URLRequest(url: try endpoint("/notes/\(id)"))
        request.httpMethod = "PATCH"
        request.setValue(managementToken, forHTTPHeaderField: "X-Management-Token")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["expires_in": expiresIn])
        let (data, status) = try await perform(request)
        switch status {
        case 200:
            struct ExpiryResponse: Decodable {
                let expiresAt: String
                enum CodingKeys: String, CodingKey { case expiresAt = "expires_at" }
            }
            guard let decoded = try? JSONDecoder().decode(ExpiryResponse.self, from: data),
                  let date = BurnPonyAPI.iso8601(decoded.expiresAt) else {
                throw BurnPonyAPIError.badResponse
            }
            return date
        case 404:
            throw BurnPonyAPIError.notFound
        default:
            throw BurnPonyAPIError.serverError(status)
        }
    }

    func registerPush(id: String, managementToken: String, apnsToken: String, sandbox: Bool) async throws {
        var request = URLRequest(url: try endpoint("/notes/\(id)/push"))
        request.httpMethod = "POST"
        request.setValue(managementToken, forHTTPHeaderField: "X-Management-Token")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "apns_token": apnsToken,
            "sandbox": sandbox,
        ])
        let (_, status) = try await perform(request)
        switch status {
        case 200:
            return
        case 404:
            throw BurnPonyAPIError.notFound
        default:
            throw BurnPonyAPIError.serverError(status)
        }
    }

    func burnNote(id: String, managementToken: String) async throws {
        var request = URLRequest(url: try endpoint("/notes/\(id)"))
        request.httpMethod = "DELETE"
        request.setValue(managementToken, forHTTPHeaderField: "X-Management-Token")
        let (_, status) = try await perform(request)
        switch status {
        case 200:
            return
        case 404:
            throw BurnPonyAPIError.notFound
        default:
            throw BurnPonyAPIError.serverError(status)
        }
    }
}
