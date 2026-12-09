import DahliaFoundation
import Foundation

package struct AudioCaptureStartInfo: Equatable {
    package let hardwareFormatDescription: String
    package let sourceFormatDescription: String
    package let targetFormatDescription: String
    package let capturePath: MicrophoneDiagnosticCapturePath?
    package let processingLatency: TimeInterval?
    package let diagnosticOutputDirectory: URL?

    package init(
        hardwareFormatDescription: String,
        sourceFormatDescription: String,
        targetFormatDescription: String,
        capturePath: MicrophoneDiagnosticCapturePath? = nil,
        processingLatency: TimeInterval? = nil,
        diagnosticOutputDirectory: URL? = nil
    ) {
        self.hardwareFormatDescription = hardwareFormatDescription
        self.sourceFormatDescription = sourceFormatDescription
        self.targetFormatDescription = targetFormatDescription
        self.capturePath = capturePath
        self.processingLatency = processingLatency
        self.diagnosticOutputDirectory = diagnosticOutputDirectory
    }
}
