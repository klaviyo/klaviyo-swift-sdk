//
//  InboxAPITransport.swift
//  KlaviyoCore
//
//  Authenticated transport for the Mobile Inbox API (MAGE-1701).
//

import Foundation
import OSLog

/// Raw result of an inbox API call. Header names are lowercased. Non-string header values are dropped,
/// and keys that differ only by case collapse to one entry.
///
/// `description` prints the status code only, so the body (message content, profile id) never
/// reaches a log through string interpolation.
package struct InboxAPIResponse: CustomStringConvertible, CustomDebugStringConvertible {
    package let statusCode: Int
    package let body: Data
    package let headers: [String: String]

    package init(statusCode: Int, body: Data, headers: [String: String]) {
        self.statusCode = statusCode
        self.body = body
        self.headers = headers
    }

    package var description: String {
        "InboxAPIResponse(status: \(statusCode))"
    }

    package var debugDescription: String {
        description
    }
}

/// Transport failures. Carries no URL, header or body, so it is safe to log.
package enum InboxAPITransportError: Error, Equatable {
    /// The base URL or path could not form a valid URL.
    case invalidURL
    /// The base URL is not https. The Bearer token is never sent over plain http.
    case insecureBaseURL
    /// A genuine offline condition (no connection, connection lost, data not allowed, roaming off).
    case offline
    /// Any other `URLError`, for example a timeout.
    case network(URLError.Code)
    /// The response was not an `HTTPURLResponse`.
    case notHTTPResponse
}

/// One authenticated GET and POST path for the inbox endpoints.
///
/// Deliberately separate from `KlaviyoEndpoint` and `KlaviyoAPI`: those are persisted by the
/// request queue (a token must never be), collapse the response to `Data`, apply queue retry
/// rules, and broadcast request details to SDK observers. This path sends once, returns the raw
/// response, and never logs the token, profile id, cursor or content.
///
/// The transport takes a token string and does no auth policy. Refresh on 401 and identity
/// checks belong to the caller.
package enum InboxAPITransport {
    package static let revision = "2027-01-15.pre"
    package static let mediaType = "application/vnd.api+json"
    package static let timeout: TimeInterval = 30

    // Note: a 3xx is returned as a normal response (redirects are declined, see
    // `AuthenticatedRedirectGuard`). Mapping it to an edge-block result is the caller's job.
    // `path` is logged publicly, so callers must pass a static route, never an id.

    /// Characters left unescaped in a query value (RFC 3986 unreserved).
    private static let unreserved = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )

    /// Characters allowed unescaped in a percent-encoded query (RFC 3986 pchar, `/` and `?`).
    private static let queryAllowed = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~!$&'()*+,;=:@/?"
    )

    /// `true` when `query` is safe to assign to `URLComponents.percentEncodedQuery`, which traps
    /// (rather than throws) on a space, a bare `%`, or any non-ASCII or control character.
    package static func isValidPercentEncodedQuery(_ query: String) -> Bool {
        let scalars = Array(query.unicodeScalars)
        var index = 0
        while index < scalars.count {
            let scalar = scalars[index]
            if scalar == "%" {
                guard index + 2 < scalars.count,
                      scalars[index + 1].properties.isASCIIHexDigit,
                      scalars[index + 2].properties.isASCIIHexDigit else { return false }
                index += 3
            } else {
                guard queryAllowed.contains(scalar) else { return false }
                index += 1
            }
        }
        return true
    }

    /// Percent-encodes a query value. Callers pass a cursor through untouched instead, because
    /// it arrives already encoded and encoding it again would corrupt it.
    package static func encodeQueryValue(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: unreserved) ?? value
    }

    /// - Parameter percentEncodedQuery: the full query string, already encoded, without a leading `?`.
    package static func get(
        path: String,
        percentEncodedQuery: String?,
        token: String
    ) async throws -> InboxAPIResponse {
        try await send(method: .get, path: path, percentEncodedQuery: percentEncodedQuery, body: nil, token: token)
    }

    package static func post(path: String, body: Data, token: String) async throws -> InboxAPIResponse {
        try await send(method: .post, path: path, percentEncodedQuery: nil, body: body, token: token)
    }

    private static func makeURL(path: String, percentEncodedQuery: String?) throws -> URL {
        var components = environment.apiURL()
        guard components.scheme == "https" else { throw InboxAPITransportError.insecureBaseURL }
        // Both setters below trap on bad input, and the query can carry server-supplied cursor bytes.
        guard path.hasPrefix("/") else { throw InboxAPITransportError.invalidURL }
        let query = percentEncodedQuery.flatMap { $0.isEmpty ? nil : $0 }
        if let query, !isValidPercentEncodedQuery(query) {
            throw InboxAPITransportError.invalidURL
        }
        components.path = path
        components.percentEncodedQuery = query
        guard components.host != nil, let url = components.url else { throw InboxAPITransportError.invalidURL }
        return url
    }

    private static func send(
        method: HTTPMethod,
        path: String,
        percentEncodedQuery: String?,
        body: Data?,
        token: String
    ) async throws -> InboxAPIResponse {
        let url = try makeURL(path: path, percentEncodedQuery: percentEncodedQuery)

        var request = URLRequest(url: url)
        request.httpMethod = method.rawValue
        request.timeoutInterval = timeout
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.httpShouldHandleCookies = false
        // Per-request values override the session defaults (content-type and accept are json there).
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(revision, forHTTPHeaderField: "revision")
        request.setValue(mediaType, forHTTPHeaderField: "accept")
        // ponytail: the test header is a pre-release gate, drop it when the revision loses `.pre`.
        if revision.hasSuffix(".pre") {
            request.setValue("true", forHTTPHeaderField: "x-klaviyo-api-test")
        }
        if let body {
            request.setValue(mediaType, forHTTPHeaderField: "content-type")
            request.httpBody = body
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await environment.networkSession().data(request)
        } catch let error as URLError {
            // A cancelled task must stay cancelled, not become a retryable failure.
            if error.code == .cancelled {
                throw CancellationError()
            }
            throw error.isConnectivityError ? InboxAPITransportError.offline : .network(error.code)
        }
        guard let http = response as? HTTPURLResponse else { throw InboxAPITransportError.notHTTPResponse }

        var headers = [String: String]()
        for (key, value) in http.allHeaderFields {
            if let key = key as? String, let value = value as? String {
                headers[key.lowercased()] = value
            }
        }
        if #available(iOS 14.0, *) {
            Logger.networking.debug("inbox \(method.rawValue, privacy: .public) \(path, privacy: .public) -> \(http.statusCode, privacy: .public)")
        }
        return InboxAPIResponse(statusCode: http.statusCode, body: data, headers: headers)
    }
}

/// Session delegate that declines redirects on authenticated requests.
///
/// URLSession follows redirects by default. It strips `Authorization` but forwards every other
/// header and the query string, so an edge redirect would leak `profile_id` to another host and
/// hide the block behind a 200. Declining surfaces the 3xx as a normal response. Requests with
/// no `Authorization` header keep the default behavior, so existing SDK traffic is unchanged.
final class AuthenticatedRedirectGuard: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection _: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        // `value(forHTTPHeaderField:)` is case-insensitive.
        let authenticated = task.originalRequest?.value(forHTTPHeaderField: "Authorization") != nil
        completionHandler(authenticated ? nil : request)
    }
}
