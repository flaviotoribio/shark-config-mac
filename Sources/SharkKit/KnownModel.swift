import Foundation

/// All models share the USB vendor ID and the 2.4G dongle. The model byte at the start of every
/// status report tells them apart, as does the product ID when wired
public struct KnownModel: Equatable, Sendable {
    public let id: UInt8
    /// A stable number for the model, 1 to 18
    public let slot: Int
    public let name: String
    public let wiredProductID: Int
    /// The product ID the model gives over Bluetooth, next to Bluetooth's own vendor ID
    public let bluetoothProductID: Int
    public let dpiEncoding: DPIEncoding
    public let polling: PollingScheme
    public let sensorLayout: SensorLayout
    /// Empty where the model has no such option
    public let liftOffDistances: [LiftOffDistance]
    /// Whether the battery level arrives in tenths instead of as a percentage
    public let batteryInTenths: Bool
    /// Whether the model has a lighting effect to set
    public let hasLighting: Bool
    /// What one step of the sleep timer is worth
    public let sleepStepSeconds: Int
    /// Set on variants, units that carry another model's product ID and model byte: bytes 4 to 7
    /// of their version report all hold this value
    public let versionMarker: UInt8?

    /// Set where a unit is known to return its button report in the order it accepts it,
    /// though the model in its slot is not
    let returnsButtons: Bool

    public var buttonLayout: ButtonLayout {
        var layout = ButtonLayout.layout(forSlot: slot)
        if returnsButtons { layout.isReadable = true }
        return layout
    }
    public var readsButtons: Bool { buttonLayout.isReadable }
    public var macroFormat: MacroFormat { MacroFormat.format(forSlot: slot) }
    public var displayName: String { "Attack Shark \(name)" }
    public var maximumDPI: Int { dpiEncoding.values.last ?? 0 }
    public var isVariant: Bool { versionMarker != nil }
    /// For a variant: the model its identifiers name
    public var identifiesAs: KnownModel? {
        isVariant ? KnownModel.with(wiredProductID: wiredProductID) : nil
    }
    /// A line for reports meant for debugging, saying a variant is not the model of that name in the table
    public var variantNote: String? {
        identifiesAs.map { "\(name) with the \($0.name)'s identifiers, handled as table slot \(slot)" }
    }

    /// Some variants acknowledge a settings report and ignore it unless a profiles report
    /// came right before it. The mouse's own profiles are sent back to it for that
    public var needsWritePreamble: Bool { isVariant }
    /// Models from slot 7 on announce a rate change as positions in the rate lists; the earlier
    /// ones send the code stored in the polling report
    var pollingEventHoldsPositions: Bool { slot >= 7 }

    /// The rates on offer. Rates above 1000 Hz do not pass through the standard dongle
    public func pollingRates(isWired: Bool) -> [Int] {
        isWired ? polling.rates : polling.rates.filter { $0 <= PollingScheme.standardRates.last! }
    }

    /// The polling setting a rate-change event announces
    public func polling(fromEvent value: UInt8) -> Polling {
        Polling(code: polling.code(fromEvent: value, holdsPositions: pollingEventHoldsPositions), scheme: polling)
    }

    /// The percentage for a battery level as the mouse reports it
    /// The lighting mode a light-button event announces. Variants send it as it is, later
    /// ones in the high half of the byte
    public func lightMode(fromEvent value: UInt8) -> Int {
        Int(isVariant ? value : value >> 4)
    }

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
        lighting: Bool = false,
        sleepStep: Int = 30,
        marker: UInt8? = nil,
        returnsButtons: Bool = false,
        bluetooth: Int? = nil
    ) {
        bluetoothProductID = bluetooth ?? Int(id)
        self.returnsButtons = returnsButtons
        self.id = id
        self.slot = slot
        self.name = name
        wiredProductID = wired
        dpiEncoding = dpi
        self.polling = polling
        sensorLayout = sensor
        liftOffDistances = liftOff
        batteryInTenths = tenths
        hasLighting = lighting
        sleepStepSeconds = sleepStep
        versionMarker = marker
    }

    private static let oneOrTwoMillimeters: [LiftOffDistance] = [.oneMillimeter, .twoMillimeters]
    private static let fromPointSevenMillimeters: [LiftOffDistance] = [.pointSevenMillimeters] + oneOrTwoMillimeters

    // swift-format-ignore
    public static let all: [KnownModel] = [
        KnownModel(0x85,  1, "X6",      0x2055, .linear(520), sensor: .plainWithMotionSync, tenths: true, lighting: true),
        KnownModel(0x4d,  2, "X3",      0x201b, .linear(520), sensor: .plainWithMotionSync, tenths: true),
        KnownModel(0x10,  3, "R1",      0xfa61, .table(280), tenths: true, lighting: true, bluetooth: 0x40),
        KnownModel(0x55,  4, "X11",     0xfa55, .table(320), lighting: true),
        KnownModel(0x4e,  5, "X3 Max",  0x201c, .linearExtended(720, above: 600), sensor: .packed, liftOff: fromPointSevenMillimeters),
        KnownModel(0xb1,  6, "X1",      0x2111, .linearExtended(660, above: 520), sensor: .packed, liftOff: oneOrTwoMillimeters),
        KnownModel(0xbe,  7, "X11 Pro", 0x211d, .table(340), polling: .dual),
        KnownModel(0x01,  8, "X3 Pro",  0x211f, .linear(520), polling: .extended, sensor: .separate, liftOff: oneOrTwoMillimeters, sleepStep: 10),
        KnownModel(0x03,  9, "V5 SE",   0x2121, .table(340)),
        KnownModel(0x07, 10, "X11 SE",  0x2125, .table(340)),
        KnownModel(0x02, 11, "X8 SE",   0x2120, .table(350, tripled: true)),
        KnownModel(0x06, 12, "X8 Plus", 0x2124, .linearExtended(660, above: 520), sensor: .packed, liftOff: oneOrTwoMillimeters),
        KnownModel(0x08, 13, "X8 Pro",  0x2126, .linearExtended(660, above: 520), polling: .dual, sensor: .packed, liftOff: oneOrTwoMillimeters),
        KnownModel(0x04, 14, "G3",      0x2122, .table(350, tripled: true)),
        KnownModel(0x0e, 15, "G3 Pro",  0x212c, .table(350, tripled: true)),
        KnownModel(0xe5, 16, "V3 Pro",  0x2155, .table(350, tripled: true)),
        KnownModel(0x24, 17, "V6",      0x2224, .table(350, tripled: true), bluetooth: 0x224),
        KnownModel(0xea, 18, "V3",      0x215a, .table(350, tripled: true)),
    ]

    /// Units that carry the R1's identifiers and otherwise work like the model in the same slot
    // swift-format-ignore
    public static let variants: [KnownModel] = [
        KnownModel(0x10, 1, "X6", 0xfa61, .linear(520), sensor: .plainWithMotionSync, tenths: true, lighting: true, marker: 0x81, bluetooth: 0x40),
        KnownModel(0x10, 2, "X3", 0xfa61, .linear(520), sensor: .separate, liftOff: oneOrTwoMillimeters, tenths: true, marker: 0x80, returnsButtons: true, bluetooth: 0x40),
    ]

    /// For a write that is read back: tells whether two reports hold the same settings even
    /// though their bytes differ. Only the DPI report has bytes a mouse may return differently
    public func holdSameSettings(as key: ReportKey) -> (([UInt8], [UInt8]) -> Bool)? {
        guard key == .dpi else { return nil }
        let (encoding, layout) = (dpiEncoding, sensorLayout)
        return { sent, readBack in
            guard let a = DPISettings(report: sent, encoding: encoding),
                  let b = DPISettings(report: readBack, encoding: encoding),
                  b.checksumOK
            else { return false }
            let stagesMatch = zip(a.stages, b.stages).allSatisfy {
                $0.isEnabled == $1.isEnabled && $0.color == $1.color && $0.dpi == $1.dpi
                    && ($0.dpi != nil || $0.stored == $1.stored)
            }
            return stagesMatch && a.activeStage == b.activeStage
                && SensorOptions(report: sent, layout: layout) == SensorOptions(report: readBack, layout: layout)
        }
    }

    /// Every model a mouse with this model's identifiers can be: the model itself, then the
    /// variants that carry them
    public var candidates: [KnownModel] {
        guard !isVariant else { return [self] }
        return [self] + KnownModel.variants.filter { $0.id == id }
    }

    /// The variant the version report reveals, or this model
    public func refined(byVersionReport report: [UInt8]) -> KnownModel {
        guard report.count >= 8 else { return self }
        let variant = candidates.first { unit in
            unit.isVariant && report[4..<8].allSatisfy { $0 == unit.versionMarker }
        }
        return variant ?? self
    }

    /// The model a version report names, or nil when it fits none of the models sharing these
    /// identifiers. The R1 leaves the bytes after its version empty
    public func recognized(byVersionReport report: [UInt8]) -> KnownModel? {
        let refined = refined(byVersionReport: report)
        guard refined == self, candidates.count > 1 else { return refined }
        return report.count >= 8 && report[5..<8].allSatisfy { $0 == 0 } ? self : nil
    }

    /// The one model sharing these identifiers whose fixed buttons a button report shows
    public func recognized(byButtonReport report: [UInt8]) -> KnownModel? {
        let fitting = candidates.filter { $0.buttonLayout.fits(report) }
        return fitting.count == 1 ? fitting[0] : nil
    }

    public static func with(id: UInt8) -> KnownModel? { all.first { $0.id == id } }
    public static func with(wiredProductID: Int) -> KnownModel? { all.first { $0.wiredProductID == wiredProductID } }
    public static func with(bluetoothProductID: Int) -> KnownModel? { all.first { $0.bluetoothProductID == bluetoothProductID } }
}
