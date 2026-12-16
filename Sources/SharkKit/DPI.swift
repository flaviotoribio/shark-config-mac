import Foundation

// Report 04 holds the DPI stages and, in a few bytes that differ per model,
// the sensor options (see SensorOptions.swift).
//
//   byte 5        which stages are on, one bit per stage
//   bytes 6, 7    per-stage flags, where the model's DPI encoding uses them
//   bytes 8-15    low byte of each stage
//   bytes 16-23   high byte of each stage
//   byte 24       stage in use, counted from 1
//   bytes 25-48   one RGB color per stage
//   bytes 50, 51  checksum

private enum Layout {
    static let stageCount = 8
    static let enabledMask = 5
    static let flagsA = 6
    static let flagsB = 7
    static let lowBytes = 8
    static let highBytes = 16
    static let activeStage = 24
    static let colors = 25
}

public struct DPIStage: Equatable, Sendable {
    public let isEnabled: Bool
    /// Nil when the stored bytes are not a value this model can hold
    public let dpi: Int?
    public let color: RGB
    /// The bytes as stored, kept so a stage this app cannot decode is written back unchanged
    let stored: DPIEncoding.Stored
}

public struct DPISettings: Equatable, Sendable {
    public static let minimumDPI = 50

    /// Always 8 entries
    public let stages: [DPIStage]
    /// Zero-based index of the stage in use
    public var activeStage: Int
    public let checksumOK: Bool

    public var activeDPI: Int? { stages.indices.contains(activeStage) ? stages[activeStage].dpi : nil }
    public var enabledCount: Int { stages.filter(\.isEnabled).count }

    public init?(report d: [UInt8], encoding: DPIEncoding) {
        guard d.count >= ReadSpec.dpi.length else { return nil }
        stages = (0..<Layout.stageCount).map { i in
            let bit: UInt8 = 1 << i
            let stored = DPIEncoding.Stored(
                low: d[Layout.lowBytes + i],
                high: d[Layout.highBytes + i],
                flagA: d[Layout.flagsA] & bit != 0,
                flagB: d[Layout.flagsB] & bit != 0
            )
            let color = Layout.colors + i * 3
            return DPIStage(
                isEnabled: d[Layout.enabledMask] & bit != 0,
                dpi: encoding.decode(stored),
                color: RGB(r: d[color], g: d[color + 1], b: d[color + 2]),
                stored: stored
            )
        }
        activeStage = Int(d[Layout.activeStage]) - 1
        checksumOK = Checksum.matches(d, at: ReadSpec.dpi.checksumIndex!)
    }
}

public struct DPIDraft: Equatable, Sendable {
    public struct Stage: Equatable, Sendable {
        public var dpi: Int
        public var color: RGB
    }

    /// Always 8 entries; only the first `stageCount` are turned on
    public var stages: [Stage]
    /// 1 to 8. Stages are turned on in order
    public var stageCount: Int
    /// Zero-based; always below `stageCount`
    public var activeStage: Int

    public init(stages: [Stage], stageCount: Int, activeStage: Int) {
        self.stages = stages
        self.stageCount = stageCount
        self.activeStage = activeStage
    }

    public init(_ settings: DPISettings, encoding: DPIEncoding) {
        var previous = 800
        stages = settings.stages.map { stage in
            let dpi = stage.dpi ?? encoding.nearest(previous + 800)
            previous = dpi
            return Stage(dpi: dpi, color: stage.color)
        }
        stageCount = max(1, settings.stages.prefix(while: \.isEnabled).count)
        activeStage = min(max(settings.activeStage, 0), stageCount - 1)
    }

    /// Starts from the report read from the mouse and replaces only the stage data, so every other
    /// byte is sent back unchanged. `clearingUnusedStages` stores zeros in the stages that are off,
    /// as a new mouse holds them
    public func writeReport(
        basedOn original: [UInt8],
        encoding: DPIEncoding,
        clearingUnusedStages: Bool = false
    ) -> [UInt8]? {
        let spec = ReadSpec.dpi
        guard original.count == spec.length,
              original[0] == spec.id,
              stages.count == Layout.stageCount,
              (1...Layout.stageCount).contains(stageCount),
              (0..<stageCount).contains(activeStage),
              let current = DPISettings(report: original, encoding: encoding)
        else { return nil }
        var d = original
        spec.stampHeader(on: &d)

        var maskA: UInt8 = 0
        var maskB: UInt8 = 0
        for (i, stage) in stages.enumerated() {
            // A stage that is off and holds bytes this app cannot decode
            // (normally zeros: never set) keeps them exactly as they were
            let isUnused = i >= stageCount
            let keepsStoredBytes = isUnused && current.stages[i].dpi == nil
            let empty = DPIEncoding.Stored(low: 0, high: 0, flagA: false, flagB: false)
            guard let stored = isUnused && clearingUnusedStages
                ? empty : keepsStoredBytes ? current.stages[i].stored : encoding.encode(dpi: stage.dpi)
            else { return nil }
            d[Layout.lowBytes + i] = stored.low
            d[Layout.highBytes + i] = stored.high
            if stored.flagA { maskA |= 1 << i }
            if stored.flagB { maskB |= 1 << i }
            let color = Layout.colors + i * 3
            d[color] = stage.color.r
            d[color + 1] = stage.color.g
            d[color + 2] = stage.color.b
        }
        d[Layout.enabledMask] = UInt8((1 << stageCount) - 1)
        d[Layout.activeStage] = UInt8(activeStage + 1)
        if encoding.usesFlagA { d[Layout.flagsA] = maskA }
        switch encoding.flagB {
        case .copyOfA: d[Layout.flagsB] = maskA
        case .own: d[Layout.flagsB] = maskB
        case .zero: d[Layout.flagsB] = 0
        case .notDPI: break
        }

        Checksum.write(into: &d, at: spec.checksumIndex!)
        return d
    }
}
