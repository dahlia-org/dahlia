import DahliaAI
import DahliaUI

/// Starts the app, or runs `--install-pi` without opening it so `pi update` can call Dahlia.
@main
enum DahliaMain {
    @MainActor
    static func main() {
        let arguments = Array(CommandLine.arguments.dropFirst())
        if arguments.first == PiInstaller.commandLineFlag {
            ErrorReportingService.start()
            PiInstaller.runCommandLine(Array(arguments.dropFirst()))
        }
        DahliaApp.main()
    }
}
