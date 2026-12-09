import DahliaFoundation

package enum OAuthCallbackHTML {
    package static func html(succeeded: Bool) -> String {
        "<!doctype html><html><meta charset=\"utf-8\"><title>\(succeeded ? L10n.oauthCallbackReceived : L10n.oauthCallbackFailed)</title><p>\(succeeded ? L10n.oauthCallbackContinue : L10n.oauthCallbackRetry)</p></html>"
    }
}
