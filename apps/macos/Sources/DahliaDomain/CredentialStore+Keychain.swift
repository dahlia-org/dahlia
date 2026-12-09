package extension CredentialStore.Storage {
    static let keychain = Self(
        load: { try KeychainService.loadOrThrow(key: $0) },
        save: { try KeychainService.save(key: $0, value: $1) },
        delete: { try KeychainService.deleteOrThrow(key: $0) }
    )
}
