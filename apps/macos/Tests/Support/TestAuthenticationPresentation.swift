#if canImport(Testing)
    import DahliaFoundation
    import Foundation

    @MainActor
    struct TestAuthenticationPresentation: AuthenticationWindowPresenting {
        func open(_: URL, activatesApp _: Bool) -> Bool { false }
        func activate() {}
    }
#endif
