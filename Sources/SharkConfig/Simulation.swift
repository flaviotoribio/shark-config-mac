import SharkKit

/// Simulated mice the app can be opened with (`--simulate`), each showing how the window copes
/// with one kind of misbehavior. No real mouse is touched while simulating
enum Simulation: String, CaseIterable, Identifiable {
    case healthy = "healthy"
    case partial = "partial"
    case combinedOnly = "combined-only"
    case noReads = "no-reads"
    case noReplies = "no-replies"
    case rejectsWrites = "rejects-writes"
    case ignoresWrites = "ignores-writes"
    case olderUnknown = "older-unknown"
    case olderX6 = "older-x6"
    case dongle = "dongle"
    case x3Pro = "x3-pro"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .healthy: "R1 that answers everything"
        case .partial: "R1 that leaves DPI and lighting unanswered"
        case .combinedOnly: "V3 with its settings only in the combined report"
        case .noReads: "X11 that answers no read"
        case .noReplies: "G3 that answers no read and confirms nothing"
        case .rejectsWrites: "X11 that answers no read and rejects changes"
        case .ignoresWrites: "R1 that does not store changes"
        case .olderUnknown: "Older X3 that hides its version"
        case .olderX6: "Older X6"
        case .dongle: "R1 through the dongle"
        case .x3Pro: "X3 Pro through the dongle"
        }
    }

    func makeMouse() -> SimulatedMouse {
        typealias Behavior = SimulatedMouse.Behavior
        func model(_ slot: Int) -> KnownModel { KnownModel.all.first { $0.slot == slot }! }
        let olderX6Version: [UInt8] = [0x0b, 0x08, 0x01, 0x02, 0x81, 0x81, 0x81, 0x81]

        switch self {
        case .healthy:
            return SimulatedMouse(model: model(3), behavior: Behavior(answers: SimulatedMouse.everyReport), reports: Sample.reports)
        case .partial:
            return SimulatedMouse(model: model(3), behavior: Behavior(answers: [.version, .polling, .buttons, .profiles]))
        case .combinedOnly:
            return SimulatedMouse(model: model(18), behavior: Behavior(answers: [.version, .combined]))
        case .noReads:
            return SimulatedMouse(model: model(4), behavior: Behavior(answers: []))
        case .noReplies:
            var behavior = Behavior(answers: [])
            behavior.repliesToWrites = false
            return SimulatedMouse(model: model(14), behavior: behavior)
        case .rejectsWrites:
            var behavior = Behavior(answers: [])
            behavior.acceptsWrites = false
            behavior.storesWrites = false
            return SimulatedMouse(model: model(4), behavior: behavior)
        case .ignoresWrites:
            var behavior = Behavior(answers: SimulatedMouse.everyReport)
            behavior.storesWrites = false
            return SimulatedMouse(model: model(3), behavior: behavior, reports: Sample.reports)
        case .olderUnknown:
            // Wears the R1's identifiers but holds an older X3's settings
            var behavior = Behavior(answers: [.polling, .lighting, .dpi])
            behavior.needsPreamble = true
            return SimulatedMouse(
                model: model(3),
                behavior: behavior,
                reports: Self.defaults(for: KnownModel.olderUnits[1])
            )
        case .olderX6:
            var behavior = Behavior(answers: [.version, .polling, .lighting, .dpi])
            behavior.needsPreamble = true
            return SimulatedMouse(
                model: model(3),
                behavior: behavior,
                versionReport: olderX6Version,
                reports: Self.defaults(for: KnownModel.olderUnits[0])
            )
        case .dongle:
            var behavior = Behavior(answers: SimulatedMouse.everyReport)
            behavior.isBehindDongle = true
            return SimulatedMouse(model: model(3), behavior: behavior, reports: Sample.reports)
        case .x3Pro:
            var behavior = Behavior()
            behavior.isBehindDongle = true
            return SimulatedMouse(model: model(8), behavior: behavior)
        }
    }

    private static func defaults(for model: KnownModel) -> RawReports {
        FactoryDefaults.completing([:], for: model).raw
    }

    /// The case named after `--simulate`, or the first one
    static func named(in arguments: [String]) -> Simulation? {
        guard let flag = arguments.firstIndex(of: "--simulate") else { return nil }
        let name = arguments.dropFirst(flag + 1).first
        return name.flatMap(Simulation.init(rawValue:)) ?? .healthy
    }
}
