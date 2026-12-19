import Foundation
import SharkKit

/// One mouse, identified and read, and the commands that act on it
struct Tool {
    let device: Device
    let model: KnownModel
    let profile: Int
    /// What the mouse returned, with the model's defaults in place of the settings it did not
    let raw: RawReports
    /// The settings reports the mouse did not return
    let assumed: Set<ReportKey>

    var mouse: MouseConnection { device.mouse }

    init(device: Device, profile requested: Int?, model chosen: String?) throws {
        self.device = device
        model = try device.identifyModel(chosen: chosen)
        device.mouse.prepare(for: model)
        profile = requested ?? device.mouse.activeProfile()
        let read = device.mouse.readAll(for: model, profile: profile)
        (raw, assumed) = FactoryDefaults.completing(read, for: model, isWired: device.mouse.isWired)
    }

    func run(_ command: Command) throws {
        if mouse.transport == .bluetooth, command.needsCableOrDongle { throw ToolError.notOverBluetooth }
        switch command {
        case .help, .version, .battery, .list, .reconnect:
            preconditionFailure("handled without reading the settings")
        case .read:
            printSettings()
        case .raw:
            printRaw()
        case .polling(let hertz, let forReceiver):
            try setPolling(hertz: hertz, forReceiver: forReceiver)
        case .dpi(let stage, let dpi):
            try setDPI(stage: stage, to: dpi)
        case .dpiRewrite:
            try rewriteDPI()
        case .power(let sleepSteps, let deepSleepMinutes, let debounceSteps):
            try setPower(sleepSteps: sleepSteps, deepSleepMinutes: deepSleepMinutes, debounceSteps: debounceSteps)
        case .sensor(let angleSnap, let rippleControl):
            try setSensor(angleSnap: angleSnap, rippleControl: rippleControl)
        case .button(let slot, let function):
            try setButton(slot: slot, to: function)
        case .buttonRewrite:
            try rewriteButtons()
        case .profile(let number):
            try setProfile(number)
        case .backup(let path):
            try saveBackup(to: path)
        case .restore(let path):
            try restoreBackup(from: path)
        case .reset:
            try resetProfile()
        case .resetAll:
            try resetEverything()
        case .macro(let slot):
            try showMacro(slot: slot)
        case .macroSet(let slot, let macro):
            try setMacro(macro, slot: slot)
        }
    }

    func report(_ key: ReportKey) throws -> [UInt8] {
        guard let bytes = raw[key] else { throw ToolError.missingReport(key) }
        return bytes
    }

    /// The button report to change. A model that can't return it gets its default layout
    var buttonReport: [UInt8] { raw[.buttons] ?? model.buttonLayout.defaultReport }

    func readsBack(_ key: ReportKey) -> Bool { !assumed.contains(key) && (key != .buttons || model.readsButtons) }

    /// A change to a report the mouse did not return replaces every setting in that report
    func warnIfAssumed(_ key: ReportKey) {
        guard assumed.contains(key), key != .buttons || model.readsButtons else { return }
        printError("The mouse did not return its \(key.rawValue) report: the other settings in it are sent as defaults.")
    }

    /// Sends `new`, printing the report before, as sent and as the mouse holds it
    @discardableResult
    func apply(_ new: [UInt8], replacing original: [UInt8], as key: ReportKey) throws -> [UInt8] {
        warnIfAssumed(key)
        printRow("Before", hexString(original))
        printRow("Sending", hexString(new))
        let result = try mouse.apply(
            new,
            as: key,
            profile: profile,
            readingBack: readsBack(key),
            isSame: model.holdSameSettings(as: key)
        )
        printRow("After", hexString(result))
        return result
    }
}
