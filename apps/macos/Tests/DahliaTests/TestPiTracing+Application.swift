import DahliaAI
import DahliaFoundation
@testable import Dahlia

extension TestPiRuntime {
    init(collector: OTelCollector, transport: @escaping @Sendable (PiRuntimeService.LaunchOptions) -> TestPiTransport) {
        self.init(tracing: collector, prepareTracing: { options in
            await collector.piLaunch(mode: options.mode.rawValue, profile: options.profile.rawValue, managedPi: false)
        }, transport: transport)
    }
}
