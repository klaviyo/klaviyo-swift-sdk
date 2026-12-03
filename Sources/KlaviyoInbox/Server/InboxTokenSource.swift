//
//  InboxTokenSource.swift
//  KlaviyoInbox
//

import KlaviyoCore

/// Why a token could not be had. The adapter maps `AuthTokenError` to these.
enum InboxTokenFailure: Error, Equatable {
    /// No provider registered, or the profile has no identifier. Treated as "auth is not enabled".
    case notReady
    /// The provider failed, timed out, or returned an invalid token.
    case unavailable
    /// The company changed while waiting.
    case identityChanged

    init(_ error: AuthTokenError) {
        switch error {
        case .noProviderRegistered, .noProfileIdentifier: self = .notReady
        case .timedOut, .validationFailed: self = .unavailable
        case .companyChanged: self = .identityChanged
        }
    }
}

/// The token and identity operations the client needs. A seam so tests need no `AuthTokenManager`.
///
/// `token()` throws `InboxTokenFailure`, or `CancellationError` when the caller was cancelled.
protocol InboxTokenSource: Sendable {
    var currentGeneration: UInt64 { get }
    func token() async throws -> (token: String, generation: UInt64)
    func isCurrent(_ token: String) async -> Bool
    /// Discards a token the server rejected and waits for a replacement. Never throws.
    func replaceRejected() async
}

struct AuthTokenManagerTokenSource: InboxTokenSource {
    let manager: AuthTokenManager

    init(manager: AuthTokenManager = .shared) {
        self.manager = manager
    }

    var currentGeneration: UInt64 {
        manager.currentIdentityGeneration
    }

    func token() async throws -> (token: String, generation: UInt64) {
        do {
            let refresh = try await manager.currentTokenRefresh(mode: .background)
            return (refresh.token, refresh.generation)
        } catch let error as AuthTokenError {
            throw InboxTokenFailure(error)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // The provider's own error. Its text is not logged: it may carry token material.
            throw InboxTokenFailure.unavailable
        }
    }

    func isCurrent(_ token: String) async -> Bool {
        await manager.isCurrentToken(token)
    }

    func replaceRejected() async {
        await manager.refreshRejectedToken()
    }
}
