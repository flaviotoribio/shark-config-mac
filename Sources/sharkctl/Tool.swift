import Foundation
import SharkKit

/// One mouse, identified and read, and the commands that act on it
struct Tool {
    let device: Device
    let model: KnownModel
    let profile: Int
    let raw: RawReports

    var mouse: MouseConnection { device.mouse }

    init(device: Device, profile requested: Int?) throws {
        self.device = device
        model = try device.identifyModel()
        profile = requested ?? device.mouse.activeProfile()
        raw = try device.mouse.readAll(for: model, profile: profile)
    }

    func run(_ command: Command) throws {
        switch command {
        case .help, .version, .battery, .reconnect:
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

    func readsBack(_ key: ReportKey) -> Bool { key != .buttons || model.readsButtons }

    /// Sends `new`, printing the report before, as sent and as read back
    @discardableResult
    func apply(_ new: [UInt8], replacing original: [UInt8], as key: ReportKey) throws -> [UInt8] {
        print("before  \(hexString(original))")
        print("sending \(hexString(new))")
        let readBack = try mouse.apply(new, as: key, profile: profile, readingBack: readsBack(key))
        print("after   \(hexString(readBack))")
        return readBack
    }
}
