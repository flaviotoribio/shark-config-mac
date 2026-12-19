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
    case variantUnknown = "variant-unknown"
    case variantX6 = "variant-x6"
    case dongle = "dongle"
    case bluetooth = "bluetooth"
    case severalMice = "several-mice"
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
        case .variantUnknown: "X3 with the R1's identifiers and no version marker"
        case .variantX6: "X6 with the R1's identifiers"
        case .dongle: "R1 through the dongle"
        case .bluetooth: "R1 over Bluetooth"
        case .severalMice: "Two R1 by cable, an X11 over Bluetooth and an R1 through the dongle"
        case .x3Pro: "X3 Pro through the dongle"
        }
    }

    /// The mice a case plugs in; all but one case have a single mouse
    func makeMice() -> [SimulatedMouse] {
        guard self == .severalMice else { return [makeMouse()] }
        var onBluetooth = SimulatedMouse.Behavior()
        onBluetooth.isOnBluetooth = true
        let x11 = KnownModel.all.first { $0.slot == 4 }!
        return [Simulation.healthy.makeMouse(), Simulation.healthy.makeMouse(), SimulatedMouse(model: x11, behavior: onBluetooth), Simulation.dongle.makeMouse()]
    }

    private func makeMouse() -> SimulatedMouse {
        typealias Behavior = SimulatedMouse.Behavior
        func model(_ slot: Int) -> KnownModel { KnownModel.all.first { $0.slot == slot }! }
        let variantX6Version: [UInt8] = [0x0b, 0x08, 0x01, 0x02, 0x81, 0x81, 0x81, 0x81]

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
        case .variantUnknown:
            // Wears the R1's identifiers but holds an X3's settings
            var behavior = Behavior(answers: [.polling, .lighting, .dpi])
            behavior.needsPreamble = true
            return SimulatedMouse(
                model: model(3),
                behavior: behavior,
                reports: Self.defaults(for: KnownModel.variants[1])
            )
        case .variantX6:
            var behavior = Behavior(answers: [.version, .polling, .lighting, .dpi])
            behavior.needsPreamble = true
            return SimulatedMouse(
                model: model(3),
                behavior: behavior,
                versionReport: variantX6Version,
                reports: Self.defaults(for: KnownModel.variants[0])
            )
        case .dongle:
            var behavior = Behavior(answers: SimulatedMouse.everyReport)
            behavior.isBehindDongle = true
            return SimulatedMouse(model: model(3), behavior: behavior, reports: Sample.reports)
        case .severalMice:
            return Simulation.healthy.makeMouse()
        case .bluetooth:
            var behavior = Behavior(answers: SimulatedMouse.everyReport)
            behavior.isOnBluetooth = true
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
