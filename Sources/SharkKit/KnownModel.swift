import Foundation

/// All models share the USB vendor ID and the 2.4G dongle. The model byte at the start of every
/// status report tells them apart, as does the product ID when wired
public struct KnownModel: Equatable, Sendable {
    public let id: UInt8
    /// A stable number for the model, 1 to 18
    public let slot: Int
    public let name: String
    public let wiredProductID: Int
    public let dpiEncoding: DPIEncoding
    public let polling: PollingScheme
    public let sensorLayout: SensorLayout
    /// Empty where the model has no such option
    public let liftOffDistances: [LiftOffDistance]
    /// Whether the battery level arrives in tenths instead of as a percentage
    public let batteryInTenths: Bool
    /// Set on older units that carry another model's product ID and model byte: bytes 4 to 7
    /// of their version report all hold this value
    public let versionMarker: UInt8?

    public var buttonLayout: ButtonLayout { ButtonLayout.layout(forSlot: slot) }
    public var readsButtons: Bool { buttonLayout.isReadable }
    public var macroFormat: MacroFormat { MacroFormat.format(forSlot: slot) }
    public var displayName: String { "Attack Shark \(name)" }
    public var maximumDPI: Int { dpiEncoding.values.last ?? 0 }

    /// The percentage for a battery level as the mouse reports it
    public func batteryPercent(level: UInt8) -> Int {
        batteryInTenths ? min(Int(level), 10) * 10 : min(Int(level), 100)
    }

    private init(
        _ id: UInt8,
        _ slot: Int,
        _ name: String,
        _ wired: Int,
        _ dpi: DPIEncoding,
        polling: PollingScheme = .standard,
        sensor: SensorLayout = .plain,
        liftOff: [LiftOffDistance] = [],
        tenths: Bool = false,
        marker: UInt8? = nil
    ) {
        self.id = id
        self.slot = slot
        self.name = name
        wiredProductID = wired
        dpiEncoding = dpi
        self.polling = polling
        sensorLayout = sensor
        liftOffDistances = liftOff
        batteryInTenths = tenths
        versionMarker = marker
    }

    private static let oneOrTwoMillimeters: [LiftOffDistance] = [.oneMillimeter, .twoMillimeters]
    private static let fromPointSevenMillimeters: [LiftOffDistance] = [.pointSevenMillimeters] + oneOrTwoMillimeters

    // swift-format-ignore
    public static let all: [KnownModel] = [
        KnownModel(0x85,  1, "X6",      0x2055, .linear(520), sensor: .plainWithMotionSync, tenths: true),
        KnownModel(0x4d,  2, "X3",      0x201b, .linear(520), sensor: .plainWithMotionSync, tenths: true),
        KnownModel(0x10,  3, "R1",      0xfa61, .table(280), tenths: true),
        KnownModel(0x55,  4, "X11",     0xfa55, .table(320)),
        KnownModel(0x4e,  5, "X3 Max",  0x201c, .linearExtended(720, above: 600), sensor: .packed, liftOff: fromPointSevenMillimeters),
        KnownModel(0xb1,  6, "X1",      0x2111, .linearExtended(660, above: 520), sensor: .packed, liftOff: oneOrTwoMillimeters),
        KnownModel(0xbe,  7, "X11 Pro", 0x211d, .table(340), polling: .dual),
        KnownModel(0x01,  8, "X3 Pro",  0x211f, .linear(520), polling: .extended, sensor: .separate, liftOff: oneOrTwoMillimeters),
        KnownModel(0x03,  9, "V5 SE",   0x2121, .table(340)),
        KnownModel(0x07, 10, "X11 SE",  0x2125, .table(340)),
        KnownModel(0x02, 11, "X8 SE",   0x2120, .table(350, tripled: true)),
        KnownModel(0x06, 12, "X8 Plus", 0x2124, .linearExtended(660, above: 520), sensor: .packed, liftOff: oneOrTwoMillimeters),
        KnownModel(0x08, 13, "X8 Pro",  0x2126, .linearExtended(660, above: 520), polling: .dual, sensor: .packed, liftOff: oneOrTwoMillimeters),
        KnownModel(0x04, 14, "G3",      0x2122, .table(350, tripled: true)),
        KnownModel(0x0e, 15, "G3 Pro",  0x212c, .table(350, tripled: true)),
        KnownModel(0xe5, 16, "V3 Pro",  0x2155, .table(350, tripled: true)),
        KnownModel(0x24, 17, "V6",      0x2224, .table(350, tripled: true)),
        KnownModel(0xea, 18, "V3",      0x215a, .table(350, tripled: true)),
    ]

    /// Units sold before their model had identifiers of its own. They answer as an R1 and
    /// otherwise work like the model in the same slot
    // swift-format-ignore
    public static let olderUnits: [KnownModel] = [
        KnownModel(0x10, 1, "X6 (older version)", 0xfa61, .linear(520), sensor: .separate, liftOff: oneOrTwoMillimeters, tenths: true, marker: 0x81),
        KnownModel(0x10, 2, "X3 (older version)", 0xfa61, .linear(520), sensor: .separate, liftOff: oneOrTwoMillimeters, tenths: true, marker: 0x80),
    ]

    /// The older unit the version report reveals, or this model
    public func refined(byVersionReport report: [UInt8]) -> KnownModel {
        guard report.count >= 8 else { return self }
        let older = KnownModel.olderUnits.first { unit in
            unit.id == id && report[4..<8].allSatisfy { $0 == unit.versionMarker }
        }
        return older ?? self
    }

    public static func with(id: UInt8) -> KnownModel? { all.first { $0.id == id } }
    public static func with(wiredProductID: Int) -> KnownModel? { all.first { $0.wiredProductID == wiredProductID } }
}
