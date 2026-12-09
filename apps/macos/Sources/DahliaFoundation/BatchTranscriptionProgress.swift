package struct BatchTranscriptionProgress: Equatable, Sendable {
    package var isDownloadingArchive = false
    package let completedFileCount: Int
    package let totalFileCount: Int

    package init(isDownloadingArchive: Bool = false, completedFileCount: Int, totalFileCount: Int) {
        self.isDownloadingArchive = isDownloadingArchive
        self.completedFileCount = completedFileCount
        self.totalFileCount = totalFileCount
    }
}
