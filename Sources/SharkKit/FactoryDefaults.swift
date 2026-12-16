import Foundation

/// The settings a profile holds when the mouse is new. There is no reset command in the
/// firmware, so a reset writes these values like any other change
public enum FactoryDefaults {
    static let stageCount = 6
    static let activeStage = 1
    static let pollingHertz = 1000
    static let fastestPollingHertz = 8000
    /// The model that ships at its fastest rate and with stage colors 4 and 5 the other way round
    private static let fastModelSlot = 8
    /// The model that ships with ripple control off
    private static let rippleOffSlot = 1
    /// The last settings byte of the DPI report is a constant that differs by model
    private static func dpiReportConstant(forSlot slot: Int) -> UInt8 {
        switch slot {
        case 1, 2: 1
        case 5: 0
        case 8: 3
        default: 2
        }
    }

    static func power(for model: KnownModel) -> PowerSettings {
        PowerSettings(sleepSteps: 1, deepSleepMinutes: 10, debounceSteps: 4, sleepStepSeconds: model.sleepStepSeconds)
    }
    static let stageColors = [
        RGB(r: 0xff, g: 0x00, b: 0x00),
        RGB(r: 0x00, g: 0xff, b: 0x00),
        RGB(r: 0x00, g: 0x00, b: 0xff),
        RGB(r: 0xff, g: 0xff, b: 0x00),
        RGB(r: 0x00, g: 0xff, b: 0xff),
        RGB(r: 0xff, g: 0x00, b: 0xff),
        RGB(r: 0xff, g: 0x40, b: 0x00),
        RGB(r: 0xff, g: 0xff, b: 0xff),
    ]

    public static let profiles = ProfileSettings(current: 1, count: 1)

    public static func lighting(for model: KnownModel) -> LightingEffect {
        LightingEffect(
            mode: model.slot == rippleOffSlot ? 5 : 0,
            speed: 6,
            brightness: 8,
            color: model.isOlderUnit && !model.hasLighting ? RGB(r: 0x00, g: 0x00, b: 0xff) : RGB(r: 0x00, g: 0xff, b: 0x00)
        )
    }

    /// Slider positions of the six default stages
    static func stagePositions(forSlot slot: Int) -> [Int] {
        switch slot {
        case 1: [16, 24, 32, 64, 112, 520]
        case 2, 8: [16, 32, 48, 64, 100, 520]
        case 3: [16, 32, 48, 64, 100, 280]
        case 4, 7, 10: [16, 32, 48, 64, 100, 320]
        case 5: [24, 48, 64, 112, 160, 720]
        case 6, 12, 13: [24, 48, 64, 112, 160, 660]
        case 9: [16, 32, 48, 64, 160, 220]
        default: [16, 32, 48, 64, 160, 350]
        }
    }

    public static func stages(for model: KnownModel) -> [Int] {
        stagePositions(forSlot: model.slot).map { model.dpiEncoding.dpi(atPosition: $0) }
    }

    public static func dpi(for model: KnownModel) -> DPIDraft {
        let values = stages(for: model)
        var colors = stageColors
        if model.slot == fastModelSlot { colors.swapAt(3, 4) }
        let stages = colors.enumerated().map { index, color in
            DPIDraft.Stage(dpi: values[min(index, values.count - 1)], color: color)
        }
        return DPIDraft(stages: stages, stageCount: stageCount, activeStage: activeStage)
    }

    /// The older units with a lift-off setting ship with ripple control and motion sync off
    public static func sensor(for model: KnownModel) -> SensorOptions {
        let hasLiftOff = !model.liftOffDistances.isEmpty
        let startsPlain = model.isOlderUnit && hasLiftOff
        return SensorOptions(
            angleSnap: false,
            rippleControl: model.slot != rippleOffSlot && !startsPlain,
            motionSync: model.sensorLayout.hasMotionSync ? !startsPlain : nil,
            liftOffDistance: hasLiftOff ? .oneMillimeter : nil
        )
    }

    /// The rate a new mouse uses. The fastest rates do not pass through the standard dongle
    static func pollingHertz(for model: KnownModel, isWired: Bool) -> Int {
        model.slot == fastModelSlot && isWired ? fastestPollingHertz : pollingHertz
    }

    /// A report holding the model's defaults, for a mouse that does not return that report
    /// Nil for reports that are not settings
    public static func report(_ key: ReportKey, for model: KnownModel, isWired: Bool = true) -> [UInt8]? {
        let spec = ReadSpec.spec(for: key)
        var blank = [UInt8](repeating: 0, count: spec.length)
        spec.stampHeader(on: &blank)
        switch key {
        case .polling:
            return Polling(code: 0, scheme: model.polling).writeReport(
                hertz: pollingHertz(for: model, isWired: isWired),
                receiverHertz: model.polling.receiverRates.isEmpty ? nil : pollingHertz
            )
        case .lighting:
            return lighting(for: model).writeReport(basedOn: blank).flatMap { power(for: model).writeReport(basedOn: $0) }
        case .dpi:
            blank[ReadSpec.dpi.checksumIndex! - 1] = dpiReportConstant(forSlot: model.slot)
            return dpi(for: model)
                .writeReport(basedOn: blank, encoding: model.dpiEncoding, clearingUnusedStages: true)
                .flatMap { sensor(for: model).writeReport(basedOn: $0, layout: model.sensorLayout) }
        case .buttons:
            return model.buttonLayout.defaultReport
        case .version, .combined, .profiles, .macro:
            return nil
        }
    }

    /// `raw` with a default report in place of each settings report the mouse did not return,
    /// and which those are
    public static func completing(
        _ raw: RawReports,
        for model: KnownModel,
        isWired: Bool = true
    ) -> (raw: RawReports, assumed: Set<ReportKey>) {
        var completed = raw
        var assumed: Set<ReportKey> = []
        for spec in ReadSpec.settings where raw[spec.key] == nil {
            completed[spec.key] = report(spec.key, for: model, isWired: isWired)
            assumed.insert(spec.key)
        }
        return (completed, assumed)
    }

    public static func buttons(for model: KnownModel, current: [UInt8]?) -> [UInt8]? {
        let layout = model.buttonLayout
        guard layout.isReadable, var report = current, report.count == ReadSpec.buttons.length else {
            return layout.defaultReport
        }
        ReadSpec.buttons.stampHeader(on: &report)
        for control in layout.controls {
            let binding = layout.defaultBinding(forSlot: control.slot)
            let at = 3 + (control.slot - 1) * 3
            report.replaceSubrange(at..<(at + 3), with: [binding.action, binding.modifiers, binding.key])
        }
        Checksum.write(into: &report, at: ReadSpec.buttons.checksumIndex!)
        return report
    }

    /// The reports that put one profile back to its defaults, built on what the mouse holds now
    /// so bytes with no known default are left alone. A report the mouse did not return is built
    /// from nothing. Macros are not touched, and lighting only when asked for
    public static func reports(
        for model: KnownModel,
        current: RawReports,
        isWired: Bool = true,
        includingLighting: Bool = false
    ) -> [(key: ReportKey, report: [UInt8])]? {
        let current = completing(current, for: model, isWired: isWired).raw
        guard let currentDPI = current[.dpi],
              let currentLighting = includingLighting
                  ? current[.lighting].flatMap({ lighting(for: model).writeReport(basedOn: $0) }) : current[.lighting],
              let currentPolling = current[.polling].flatMap({ Polling(report: $0, scheme: model.polling) }),
              let stages = dpi(for: model).writeReport(
                  basedOn: currentDPI,
                  encoding: model.dpiEncoding,
                  clearingUnusedStages: true
              ),
              let dpiReport = sensor(for: model).writeReport(basedOn: stages, layout: model.sensorLayout),
              let pollingReport = currentPolling.writeReport(
                  hertz: pollingHertz(for: model, isWired: isWired),
                  receiverHertz: model.polling.receiverRates.isEmpty ? nil : pollingHertz
              ),
              let powerReport = power(for: model).writeReport(basedOn: currentLighting),
              let buttonReport = buttons(for: model, current: current[.buttons]) else { return nil }
        return [(.polling, pollingReport), (.lighting, powerReport), (.dpi, dpiReport), (.buttons, buttonReport)]
    }
}
