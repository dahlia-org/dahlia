import DahliaFoundation

package struct SearchDictionarySnapshot: Sendable {
    package let preferred: SearchDictionaryConfiguration
    package let active: SearchDictionaryConfiguration
    package let neologdReleases: [SearchNeologdRelease]
    package let installedNeologdIDs: Set<String>
    package let userDictionaryPath: String
    package let userDictionaryError: String?

    package init(
        preferred: SearchDictionaryConfiguration,
        active: SearchDictionaryConfiguration,
        neologdReleases: [SearchNeologdRelease],
        installedNeologdIDs: Set<String>,
        userDictionaryPath: String,
        userDictionaryError: String? = nil
    ) {
        self.preferred = preferred
        self.active = active
        self.neologdReleases = neologdReleases
        self.installedNeologdIDs = installedNeologdIDs
        self.userDictionaryPath = userDictionaryPath
        self.userDictionaryError = userDictionaryError
    }
}
