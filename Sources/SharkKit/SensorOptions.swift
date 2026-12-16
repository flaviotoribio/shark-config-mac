import Foundation

/// The raw value is what the mouse stores
public enum LiftOffDistance: UInt8, CaseIterable, Sendable {
    case oneMillimeter = 0
    case twoMillimeters = 1
    case pointSevenMillimeters = 2

    public var label: String {
        switch self {
        case .oneMillimeter: "1 mm"
        case .twoMillimeters: "2 mm"
        case .pointSevenMillimeters: "0.7 mm"
        }
    }
}

/// Where a model keeps its sensor options inside the DPI report
public enum SensorLayout: Equatable, Sendable {
    /// Byte 3 is angle snapping, byte 4 ripple control
    case plain
    /// As `plain`, with angle snapping repeated in byte 6 and motion sync in byte 7
    case plainWithMotionSync
    /// One byte each: 3 lift-off distance, 4 ripple control, 6 angle snapping, 7 motion sync
    case separate
    /// Two options per byte: byte 3 is lift-off distance (high half) and ripple
    /// control (low half), byte 4 angle snapping (high) and motion sync (low)
    case packed

    var hasMotionSync: Bool { self != .plain }
    var hasLiftOffDistance: Bool { self == .separate || self == .packed }
}

public struct SensorOptions: Equatable, Sendable {
    public var angleSnap: Bool
    public var rippleControl: Bool
    /// Nil on models without the option
    public var motionSync: Bool?
    /// Nil on models without the option, and when the stored value is not one
    /// this app knows; writing then leaves the stored value alone
    public var liftOffDistance: LiftOffDistance?

    public init(angleSnap: Bool, rippleControl: Bool, motionSync: Bool? = nil, liftOffDistance: LiftOffDistance? = nil) {
        self.angleSnap = angleSnap
        self.rippleControl = rippleControl
        self.motionSync = motionSync
        self.liftOffDistance = liftOffDistance
    }

    /// `offering` are the lift-off distances the model has; a stored value outside them is not shown
    public init?(report d: [UInt8], layout: SensorLayout, offering: [LiftOffDistance] = LiftOffDistance.allCases) {
        guard d.count >= ReadSpec.dpi.length else { return nil }
        func liftOff(_ value: UInt8) -> LiftOffDistance? {
            LiftOffDistance(rawValue: value).flatMap { offering.contains($0) ? $0 : nil }
        }
        switch layout {
        case .plain:
            self.init(angleSnap: d[3] != 0, rippleControl: d[4] != 0)
        case .plainWithMotionSync:
            self.init(angleSnap: d[3] != 0, rippleControl: d[4] != 0, motionSync: d[7] != 0)
        case .separate:
            self.init(
                angleSnap: d[6] != 0,
                rippleControl: d[4] != 0,
                motionSync: d[7] != 0,
                liftOffDistance: liftOff(d[3])
            )
        case .packed:
            self.init(
                angleSnap: d[4] >> 4 != 0,
                rippleControl: d[3] & 0x0f != 0,
                motionSync: d[4] & 0x0f != 0,
                liftOffDistance: liftOff(d[3] >> 4)
            )
        }
    }

    /// The DPI report read from the mouse with only the sensor options and
    /// the checksum changed. Nil if `original` is not a DPI report
    public func writeReport(basedOn original: [UInt8], layout: SensorLayout) -> [UInt8]? {
        let spec = ReadSpec.dpi
        guard original.count == spec.length, original[0] == spec.id else { return nil }
        func byte(_ flag: Bool?) -> UInt8 { flag == true ? 1 : 0 }
        var d = original
        spec.stampHeader(on: &d)

        switch layout {
        case .plain:
            d[3] = byte(angleSnap)
            d[4] = byte(rippleControl)
        case .plainWithMotionSync:
            d[3] = byte(angleSnap)
            d[4] = byte(rippleControl)
            d[6] = byte(angleSnap)
            d[7] = byte(motionSync)
        case .separate:
            d[3] = liftOffDistance?.rawValue ?? d[3]
            d[4] = byte(rippleControl)
            d[6] = byte(angleSnap)
            d[7] = byte(motionSync)
        case .packed:
            let liftOff = liftOffDistance?.rawValue ?? d[3] >> 4
            d[3] = liftOff << 4 | byte(rippleControl)
            d[4] = byte(angleSnap) << 4 | byte(motionSync)
        }

        Checksum.write(into: &d, at: spec.checksumIndex!)
        return d
    }
}
