import Foundation

package struct GeneratedSummary: Codable, Sendable {
    package let document: SummaryDocument
    package let fileName: String
    package let markdown: String

    package init(document: SummaryDocument, fileName: String, markdown: String) {
        self.document = document
        self.fileName = fileName
        self.markdown = markdown
    }
}
