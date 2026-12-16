import Foundation

public struct Lighting: Equatable, Sendable {
    public static let modeNames = [
        "LED Off",
        "Static",
        "Breathing",
        "Neon",
        "Color Breathing",
        "Static DPI",
        "Breathing DPI",
        "Rainbow Wave",
        "Lightning",
        "Static Mixed Color",
        "Marquee",
        "Marquee 2",
    ]

    public var mode: Int
    /// 1 to 8 (stored inverted in the report)
    public let speed: Int
    /// 1 to 8
    public let brightness: Int
    public let color: RGB
    /// Idle time before the mouse sleeps, in seconds
    public let sleepSeconds: Int
    /// What one stored step of the sleep timer is worth: half a minute on most models
    public let sleepStepSeconds: Int
    /// Idle time before deep sleep, in minutes
    public let deepSleepMinutes: Int
    /// Button debounce
    public let debounceMilliseconds: Int
    public let checksumOK: Bool

    public var modeName: String {
        Lighting.modeNames.indices.contains(mode) ? Lighting.modeNames[mode] : "Unknown Mode \(mode)"
    }

    public init?(report d: [UInt8], sleepStepSeconds: Int = 30) {
        guard d.count >= ReadSpec.lighting.length else { return nil }
        self.sleepStepSeconds = sleepStepSeconds
        mode = Int(d[3] >> 4)
        speed = 9 - Int(d[4] & 0x0f)
        brightness = Int(d[5] & 0x0f)
        color = RGB(r: d[6], g: d[7], b: d[8])
        sleepSeconds = Int(d[9]) * sleepStepSeconds
        deepSleepMinutes = Int(d[4] & 0xf0 | d[5] >> 4)
        debounceMilliseconds = Int(d[10]) * 2
        checksumOK = Checksum.matches(d, at: ReadSpec.lighting.checksumIndex!)
    }
}

/// The sleep timers and button debounce, which share report 05 with the lighting bytes
public struct PowerSettings: Equatable, Sendable {
    /// Sleep timer in steps of `sleepStepSeconds`, up to 30 minutes
    public var sleepSteps: Int
    public var sleepStepSeconds: Int
    /// Deep-sleep timer in minutes, 1 to 60
    public var deepSleepMinutes: Int
    /// Debounce in 2 ms steps: 2 (4 ms) to 25 (50 ms)
    public var debounceSteps: Int

    public var sleepStepRange: ClosedRange<Int> { 1...(Self.longestSleepSeconds / sleepStepSeconds) }
    private static let longestSleepSeconds = 1800
    public static let deepSleepRange = 1...60
    public static let debounceStepRange = 2...25

    public var sleepSeconds: Int { sleepSteps * sleepStepSeconds }
    public var debounceMilliseconds: Int { debounceSteps * 2 }

    public init(sleepSteps: Int, deepSleepMinutes: Int, debounceSteps: Int, sleepStepSeconds: Int = 30) {
        self.sleepSteps = sleepSteps
        self.sleepStepSeconds = sleepStepSeconds
        self.deepSleepMinutes = deepSleepMinutes
        self.debounceSteps = debounceSteps
    }

    public init(_ lighting: Lighting) {
        sleepSteps = lighting.sleepSeconds / lighting.sleepStepSeconds
        sleepStepSeconds = lighting.sleepStepSeconds
        deepSleepMinutes = lighting.deepSleepMinutes
        debounceSteps = lighting.debounceMilliseconds / 2
    }

    /// Replaces only the three power values and the checksum in the report read from the mouse
    public func writeReport(basedOn original: [UInt8]) -> [UInt8]? {
        let spec = ReadSpec.lighting
        guard original.count == spec.length,
              original[0] == spec.id,
              sleepStepRange.contains(sleepSteps),
              PowerSettings.deepSleepRange.contains(deepSleepMinutes),
              PowerSettings.debounceStepRange.contains(debounceSteps)
        else { return nil }
        var d = original
        spec.stampHeader(on: &d)
        let deep = UInt8(deepSleepMinutes)
        d[4] = (deep & 0xf0) | (d[4] & 0x0f)
        d[5] = (deep << 4) | (d[5] & 0x0f)
        d[9] = UInt8(sleepSteps)
        d[10] = UInt8(debounceSteps)
        Checksum.write(into: &d, at: spec.checksumIndex!)
        return d
    }
}

/// Models without RGB lighting store the effect but show nothing
public struct LightingEffect: Equatable, Sendable {
    public var mode: Int
    /// 1 to 8
    public var speed: Int
    /// 1 to 8
    public var brightness: Int
    public var color: RGB

    public init(mode: Int, speed: Int, brightness: Int, color: RGB) {
        self.mode = mode
        self.speed = speed
        self.brightness = brightness
        self.color = color
    }

    public init(_ lighting: Lighting) {
        mode = lighting.mode
        speed = lighting.speed
        brightness = lighting.brightness
        color = lighting.color
    }

    /// Replaces only the lighting values and the checksum in the report read from the mouse
    public func writeReport(basedOn original: [UInt8]) -> [UInt8]? {
        let spec = ReadSpec.lighting
        guard original.count == spec.length,
              original[0] == spec.id,
              Lighting.modeNames.indices.contains(mode),
              (1...8).contains(speed),
              (1...8).contains(brightness)
        else { return nil }
        var d = original
        spec.stampHeader(on: &d)
        d[3] = UInt8(mode) << 4 | (d[3] & 0x0f)
        d[4] = (d[4] & 0xf0) | UInt8(9 - speed)
        d[5] = (d[5] & 0xf0) | UInt8(brightness)
        d[6] = color.r
        d[7] = color.g
        d[8] = color.b
        Checksum.write(into: &d, at: spec.checksumIndex!)
        return d
    }
}
