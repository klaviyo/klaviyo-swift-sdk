//
//  AuthTokenManager+RefreshIfCurrent.swift
//  KlaviyoCore
//

extension AuthTokenManager {
    /// ``refreshRejectedToken()``, but only while `token` is still the cached token of
    /// `generation`. Does nothing otherwise, so a token another refresh installed after the
    /// rejection is kept.
    ///
    /// The check and the discard run in one actor turn: ``refreshRejectedToken()`` does not
    /// suspend before it discards the cached token.
    package func refreshIfCurrent(token: String, generation: UInt64) async {
        guard generation == currentIdentityGeneration, isCurrentToken(token) else { return }
        await refreshRejectedToken()
    }
}
