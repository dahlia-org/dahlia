import DahliaDomain
import DahliaFoundation
import Foundation

/// Failures of the loopback OAuth flows that sign in to Databricks and Google provider accounts.
package enum OAuthError: LocalizedError, Equatable {
    case invalidDiscovery
    case browserCouldNotOpen
    case authorizationTimedOut
    case invalidCallback
    case stateMismatch
    case authorizationDenied
    case tokenRequestFailed(Int)
    case invalidTokenResponse
    case noCredential
    case credentialStorageFailed

    package var errorDescription: String? {
        switch self {
        case .browserCouldNotOpen:
            L10n.dahliaCloudBrowserCouldNotOpen
        case .authorizationTimedOut:
            L10n.dahliaAuthorizationTimedOut
        case .stateMismatch, .invalidCallback, .invalidDiscovery:
            L10n.dahliaUnexpectedResponse
        case .invalidTokenResponse:
            L10n.dahliaCloudInvalidTokenResponse
        case .authorizationDenied:
            L10n.dahliaAuthorizationDenied
        case let .tokenRequestFailed(status):
            L10n.dahliaHTTPError(status)
        case .noCredential:
            L10n.dahliaNotSignedIn
        case .credentialStorageFailed:
            L10n.dahliaCredentialStorageFailed
        }
    }
}

package enum OAuthSupport {
    package static func authorizationCode(from callback: URL, expectedState: String) throws -> String {
        guard callback.host == "127.0.0.1",
              callback.path == "/",
              let components = URLComponents(url: callback, resolvingAgainstBaseURL: false)
        else {
            throw OAuthError.invalidCallback
        }
        var values: [String: String] = [:]
        for item in components.queryItems ?? [] {
            guard let value = item.value, values[item.name] == nil else { throw OAuthError.invalidCallback }
            values[item.name] = value
        }
        guard values["state"] == expectedState else { throw OAuthError.stateMismatch }
        if values["error"] != nil { throw OAuthError.authorizationDenied }
        guard let code = values["code"], !code.isEmpty else { throw OAuthError.invalidCallback }
        return code
    }

    package static func sameOrigin(_ resource: String, _ origin: String) -> Bool {
        guard let resourceURL = URL(string: resource), let originURL = URL(string: origin) else { return false }
        return resourceURL.scheme?.lowercased() == originURL.scheme?.lowercased()
            && resourceURL.host?.lowercased() == originURL.host?.lowercased()
            && effectivePort(resourceURL) == effectivePort(originURL)
    }

    private static func effectivePort(_ url: URL) -> Int? {
        url.port ?? ["http": 80, "https": 443][url.scheme?.lowercased() ?? ""]
    }

    package static func formEncoded(_ parameters: [String: String]) -> String {
        parameters.sorted { $0.key < $1.key }.map { key, value in
            "\(formEncode(key))=\(formEncode(value))"
        }.joined(separator: "&")
    }

    private static func formEncode(_ value: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: ":#[]@!$&'()*+,;=")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}
