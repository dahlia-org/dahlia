import CryptoKit
import DahliaDomain
import DahliaFoundation
import Foundation
import Network

extension GoogleSignInAdapter {
    func refreshedSession(from storedSession: StoredGoogleSession) async throws -> StoredGoogleSession {
        guard storedSession.expirationDate.timeIntervalSinceNow <= Self.tokenRefreshLeeway else {
            return storedSession
        }

        guard let clientID = GoogleCalendarConfiguration.clientID else { throw GoogleSignInError.notConfigured }
        guard let refreshToken = storedSession.refreshToken else { throw GoogleSignInError.reauthenticationRequired }

        let clientSecret = await Self.loadClientSecret()
        let tokenResponse = try await refreshAccessToken(
            clientID: clientID,
            clientSecret: clientSecret,
            refreshToken: refreshToken
        )
        return StoredGoogleSession(
            account: storedSession.account,
            accessToken: tokenResponse.accessToken,
            refreshToken: tokenResponse.refreshToken ?? refreshToken,
            expirationDate: tokenResponse.expirationDate,
            grantedScopes: tokenResponse.grantedScopes ?? storedSession.grantedScopes
        )
    }

    nonisolated static func loadClientSecret() async -> String? {
        await keychainWorker.perform {
            GoogleCalendarConfiguration.clientSecret
        }
    }

    func exchangeAuthorizationCode(
        clientID: String,
        clientSecret: String?,
        redirectURL: URL,
        code: String,
        codeVerifier: String
    ) async throws -> TokenResponse {
        let body = Self.makeTokenRequestBody(
            clientID: clientID,
            clientSecret: clientSecret,
            parameters: [
                "code": code,
                "code_verifier": codeVerifier,
                "grant_type": "authorization_code",
                "redirect_uri": redirectURL.absoluteString,
            ]
        )
        return try await tokenRequest(body: body)
    }

    private func refreshAccessToken(clientID: String, clientSecret: String?, refreshToken: String) async throws -> TokenResponse {
        let body = Self.makeTokenRequestBody(
            clientID: clientID,
            clientSecret: clientSecret,
            parameters: [
                "grant_type": "refresh_token",
                "refresh_token": refreshToken,
            ]
        )
        return try await tokenRequest(body: body)
    }

    package static func makeTokenRequestBody(
        clientID: String,
        clientSecret: String?,
        parameters: [String: String]
    ) -> [String: String] {
        var body = parameters
        body["client_id"] = clientID
        if let clientSecret, !clientSecret.isEmpty {
            body["client_secret"] = clientSecret
        }
        return body
    }

    private func tokenRequest(body: [String: String]) async throws -> TokenResponse {
        var request = URLRequest(url: Self.tokenEndpoint)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.formEncoded(body).data(using: .utf8)

        let (data, response) = try await urlSession.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw GoogleSignInError.invalidTokenResponse
        }

        guard (200 ..< 300).contains(httpResponse.statusCode) else {
            throw Self.tokenRequestError(
                statusCode: httpResponse.statusCode, data: data, grantType: body["grant_type"]
            )
        }

        let payload = try JSONDecoder().decode(GoogleTokenPayload.self, from: data)
        guard let expirationDate = Calendar.current.date(byAdding: .second, value: payload.expiresIn, to: Date()) else {
            throw GoogleSignInError.invalidTokenResponse
        }

        return TokenResponse(
            accessToken: payload.accessToken,
            refreshToken: payload.refreshToken,
            expirationDate: expirationDate,
            grantedScopes: payload.grantedScopes
        )
    }

    package static func tokenRequestError(statusCode: Int, data: Data, grantType: String?) -> GoogleSignInError {
        if statusCode == 400, grantType == "refresh_token",
           let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           payload["error"] as? String == "invalid_grant" {
            return .reauthenticationRequired
        }
        let detail = responseDetail(from: data) ?? L10n.googleAccountUnexpectedResponse
        return .authorizationFailed(L10n.googleAccountHTTPError(statusCode, detail))
    }

    func fetchAccount(accessToken: String) async throws -> GoogleCalendarAccount {
        var request = URLRequest(url: Self.userInfoEndpoint)
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await urlSession.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw GoogleSignInError.invalidAuthorizationResponse
        }

        guard (200 ..< 300).contains(httpResponse.statusCode) else {
            let detail = Self.responseDetail(from: data) ?? L10n.googleAccountUnexpectedResponse
            throw GoogleSignInError.authorizationFailed(
                L10n.googleAccountHTTPError(httpResponse.statusCode, detail)
            )
        }

        let payload = try JSONDecoder().decode(UserInfoPayload.self, from: data)
        return GoogleCalendarAccount(
            id: payload.subject,
            displayName: payload.name ?? payload.email ?? L10n.googleAccountUnknown,
            email: payload.email ?? ""
        )
    }

}
