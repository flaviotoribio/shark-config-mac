import Foundation

public struct MouseSettings: Equatable, Sendable {
    public var version: FirmwareVersion?
    public var polling: Polling?
    public var lighting: Lighting?
    public var dpi: DPISettings?
    public var sensor: SensorOptions?
    public var buttons: ButtonSettings?
    public var profiles: ProfileSettings?

    public init(raw: RawReports, model: KnownModel) {
        // Older units may fill this report with something other than a version
        let holdsVersion = !model.isOlderUnit || raw[.version].map { $0.count > 2 && $0[2] == 0x01 } == true
        version = holdsVersion ? raw[.version].flatMap(FirmwareVersion.init(report:)) : nil
        polling = raw[.polling].flatMap { Polling(report: $0, scheme: model.polling) }
        lighting = raw[.lighting].flatMap { Lighting(report: $0, sleepStepSeconds: model.sleepStepSeconds) }
        dpi = raw[.dpi].flatMap { DPISettings(report: $0, encoding: model.dpiEncoding) }
        sensor = raw[.dpi].flatMap { SensorOptions(report: $0, layout: model.sensorLayout, offering: model.liftOffDistances) }
        buttons = raw[.buttons].flatMap(ButtonSettings.init(report:))
        profiles = raw[.profiles].flatMap(ProfileSettings.init(report:))
    }
}
