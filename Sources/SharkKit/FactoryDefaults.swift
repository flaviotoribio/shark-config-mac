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
    static let power = PowerSettings(sleepSteps: 1, deepSleepMinutes: 10, debounceSteps: 4)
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
            color: RGB(r: 0x00, g: 0xff, b: 0x00)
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

    public static func sensor(for model: KnownModel, current: SensorOptions) -> SensorOptions {
        SensorOptions(
            angleSnap: false,
            rippleControl: model.slot != rippleOffSlot,
            motionSync: current.motionSync.map { _ in true },
            liftOffDistance: current.liftOffDistance
        )
    }

    public static func buttons(for model: KnownModel, current: [UInt8]?) -> [UInt8]? {
        let layout = model.buttonLayout
        guard layout.isReadable else { return layout.defaultReport }
        guard var report = current, report.count == ReadSpec.buttons.length else { return nil }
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
    /// so bytes with no known default are left alone. Macros are not touched, and lighting only
    /// when asked for
    public static func reports(
        for model: KnownModel,
        current: RawReports,
        includingLighting: Bool = false
    ) -> [(key: ReportKey, report: [UInt8])]? {
        guard let currentDPI = current[.dpi],
              let currentLighting = includingLighting
                  ? current[.lighting].flatMap({ lighting(for: model).writeReport(basedOn: $0) }) : current[.lighting],
              let currentPolling = current[.polling].flatMap({ Polling(report: $0, scheme: model.polling) }),
              let sensorNow = SensorOptions(report: currentDPI, layout: model.sensorLayout),
              let stages = dpi(for: model).writeReport(basedOn: currentDPI, encoding: model.dpiEncoding),
              let dpiReport = sensor(for: model, current: sensorNow).writeReport(
                  basedOn: stages,
                  layout: model.sensorLayout
              ),
              let pollingReport = currentPolling.writeReport(
                  hertz: model.slot == fastModelSlot ? fastestPollingHertz : pollingHertz,
                  receiverHertz: model.polling.receiverRates.isEmpty ? nil : pollingHertz
              ),
              let powerReport = power.writeReport(basedOn: currentLighting),
              let buttonReport = buttons(for: model, current: current[.buttons]) else { return nil }
        return [(.polling, pollingReport), (.lighting, powerReport), (.dpi, dpiReport), (.buttons, buttonReport)]
    }
}
