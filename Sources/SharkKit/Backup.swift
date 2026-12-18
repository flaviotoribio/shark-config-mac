import Foundation

/// A mouse's settings as saved to a file: the reports exactly as the mouse returned them
public struct Backup: Equatable, Sendable {
    public static let format = "attack-shark-backup"
    /// Version 1 held one profile. Version 2 holds every profile, the stored macros and Game Mode
    public static let currentVersion = 2
    static let restorableReports: [ReportKey] = [.polling, .lighting, .dpi, .buttons]

    public enum Scope: Equatable, Sendable {
        case wholeMouse
        /// Restored into whichever profile is in use
        case oneProfile
    }

    /// Nil in files that only named the model
    public var modelID: UInt8?
    public var modelName: String
    public var deviceName: String
    public var firmware: String
    public var savedAt: Date
    public var scope: Scope
    public var profileSettings: ProfileSettings?
    /// Reports by profile number
    public var profiles: [Int: RawReports]
    /// Reports by macro number; a chained macro has several
    public var macros: [Int: [[UInt8]]]
    /// A setting of the computer, not of the mouse
    public var gameMode: Bool?

    public init(
        model: KnownModel,
        deviceName: String,
        firmware: String,
        savedAt: Date,
        profileSettings: ProfileSettings?,
        profiles: [Int: RawReports],
        macros: [Int: [[UInt8]]] = [:],
        gameMode: Bool? = nil
    ) {
        modelID = model.id
        modelName = model.displayName
        self.deviceName = deviceName
        self.firmware = firmware
        self.savedAt = savedAt
        scope = .wholeMouse
        self.profileSettings = profileSettings
        self.profiles = profiles
        self.macros = macros
        self.gameMode = gameMode
    }

    public enum RestoreError: LocalizedError, Equatable {
        case notABackup
        case newerVersion(Int)
        case otherModel(String)
        case damaged(ReportKey)
        case unsafeButtons

        public var errorDescription: String? {
            switch self {
            case .notABackup: "This file is not a backup saved by this app."
            case .newerVersion(let version):
                "This backup was saved by a newer version of this app (backup format \(version)). Update the app to restore it."
            case .otherModel(let name): "This backup is from a different model (\(name))."
            case .damaged(let key): "The \(key.rawValue) settings in this backup are damaged, so nothing was restored."
            case .unsafeButtons: "The button layout in this backup can't be used with this mouse, so nothing was restored."
            }
        }
    }

    private enum Field {
        static let format = "format"
        static let version = "formatVersion"
        static let savedAt = "savedAt"
        static let device = "device"
        static let model = "model"
        static let modelID = "modelID"
        static let firmware = "firmware"
        static let reports = "reports"
        static let profiles = "profiles"
        static let profileInUse = "profileInUse"
        static let profileCount = "profileCount"
        static let macros = "macros"
        static let gameMode = "gameMode"
    }

    public init(data: Data) throws {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object[Field.format] as? String == Self.format
        else { throw RestoreError.notABackup }
        let version = object[Field.version] as? Int ?? 1
        guard version <= Self.currentVersion else { throw RestoreError.newerVersion(version) }

        modelID = (object[Field.modelID] as? Int).flatMap(UInt8.init(exactly:))
        modelName = object[Field.model] as? String ?? ""
        deviceName = object[Field.device] as? String ?? ""
        firmware = object[Field.firmware] as? String ?? ""
        savedAt = (object[Field.savedAt] as? String).flatMap { try? Date($0, strategy: .iso8601) } ?? .distantPast
        gameMode = object[Field.gameMode] as? Bool
        macros = [:]
        profileSettings = nil

        if version == 1 {
            guard let stored = object[Field.reports] as? [String: String] else { throw RestoreError.notABackup }
            scope = .oneProfile
            profiles = [1: Self.reports(from: stored)]
            return
        }
        guard let stored = object[Field.profiles] as? [String: [String: String]] else { throw RestoreError.notABackup }
        scope = .wholeMouse
        profiles = Dictionary(uniqueKeysWithValues: stored.compactMap { number, reports in
            Int(number).map { ($0, Self.reports(from: reports)) }
        })
        if let current = object[Field.profileInUse] as? Int, let count = object[Field.profileCount] as? Int {
            profileSettings = ProfileSettings(current: current, count: count)
        }
        for (number, parts) in object[Field.macros] as? [String: [String]] ?? [:] {
            if let number = Int(number) { macros[number] = parts.map { bytes(fromHex: $0) } }
        }
    }

    private static func reports(from stored: [String: String]) -> RawReports {
        var reports = RawReports()
        for (name, text) in stored {
            if let key = ReportKey(rawValue: name) { reports[key] = bytes(fromHex: text) }
        }
        return reports
    }

    public func data() throws -> Data {
        var object: [String: Any] = [
            Field.format: Self.format,
            Field.version: Self.currentVersion,
            Field.savedAt: savedAt.formatted(.iso8601),
            Field.device: deviceName,
            Field.model: modelName,
            Field.firmware: firmware,
            Field.profiles: Dictionary(uniqueKeysWithValues: profiles.map { number, reports in
                (String(number), Dictionary(uniqueKeysWithValues: reports.map { ($0.rawValue, hexString($1)) }))
            }),
            Field.macros: Dictionary(uniqueKeysWithValues: macros.map { (String($0), $1.map(hexString)) }),
        ]
        if let modelID { object[Field.modelID] = Int(modelID) }
        if let profileSettings {
            object[Field.profileInUse] = profileSettings.current
            object[Field.profileCount] = profileSettings.count
        }
        if let gameMode { object[Field.gameMode] = gameMode }
        return try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
    }

    /// Everything to write to bring a mouse back to a backup
    public struct RestorePlan: Equatable, Sendable {
        public struct Write: Equatable, Sendable {
            public let profile: Int
            public let key: ReportKey
            public let report: [UInt8]
        }
        public var profileSettings: ProfileSettings?
        public var writes: [Write]
        public var macros: [[UInt8]]
        public var gameMode: Bool?
    }

    /// Either everything in the backup passes its checks or no plan is returned. `current` holds
    /// the mouse's present reports by profile
    public func restorePlan(on model: KnownModel, current: [Int: RawReports], profileInUse: Int) throws -> RestorePlan {
        // Models that share a model byte are told apart by name
        let sharesID = model.isVariant || model.candidates.count > 1
        // What variants were called in backups saved before 0.2.4
        let modelName = modelName.replacingOccurrences(of: " (older version)", with: "")
        guard modelID.map({ $0 == model.id && (!sharesID || modelName == model.displayName) })
            ?? (modelName == model.displayName)
        else { throw RestoreError.otherModel(modelName) }
        if let profileSettings, !profileSettings.isValid { throw RestoreError.damaged(.profiles) }
        var writes: [RestorePlan.Write] = []
        for (number, reports) in profiles.sorted(by: { $0.key < $1.key }) {
            let profile = scope == .oneProfile ? profileInUse : number
            guard (1...ProfileSettings.maximumCount).contains(profile) else { throw RestoreError.damaged(.profiles) }
            writes += try Self.checked(reports, on: model, current: current[profile] ?? [:]).map {
                RestorePlan.Write(profile: profile, key: $0.key, report: $0.report)
            }
        }
        return RestorePlan(
            profileSettings: scope == .wholeMouse ? profileSettings : nil,
            writes: writes,
            macros: try checkedMacros(on: model),
            gameMode: gameMode
        )
    }

    private static func checked(
        _ reports: RawReports,
        on model: KnownModel,
        current: RawReports
    ) throws -> [(key: ReportKey, report: [UInt8])] {
        try restorableReports.compactMap { key in
            guard key != .buttons || model.readsButtons, let report = reports[key] else { return nil }
            let spec = ReadSpec.spec(for: key)
            guard report.first == spec.id, spec.isPlausible(report, throughDongle: true) else { throw RestoreError.damaged(key) }
            if key == .polling, Polling(report: report, scheme: model.polling)?.hertz == nil {
                throw RestoreError.damaged(key)
            }
            if key == .buttons {
                guard isSafe(buttons: report, insteadOf: current[.buttons], layout: model.buttonLayout) else {
                    throw RestoreError.unsafeButtons
                }
            }
            return (key, report)
        }
    }

    private func checkedMacros(on model: KnownModel) throws -> [[UInt8]] {
        let format = model.macroFormat
        let owned = Set(model.buttonLayout.macroNumbers.values)
        return try macros.sorted(by: { $0.key < $1.key }).flatMap { number, parts in
            let numbered = parts.enumerated().allSatisfy { $1.count > 2 && Int($1[2]) == number + $0 }
            guard owned.contains(number), numbered, format.macro(from: parts) != nil else {
                throw RestoreError.damaged(.macro)
            }
            return parts.map(format.writable)
        }
    }

    /// The mode switch must stay where it is, and one button must stay Left Click
    private static func isSafe(buttons report: [UInt8], insteadOf current: [UInt8]?, layout: ButtonLayout) -> Bool {
        guard let new = ButtonSettings(report: report), let old = current.flatMap(ButtonSettings.init(report:))
        else { return false }
        let modeKeyUnmoved = zip(new.slots, old.slots).allSatisfy { $0.binding.isModeKey == $1.binding.isModeKey }
        let leftClick = ButtonFunction.leftClick.binding
        let hasLeftClick = layout.controls.contains { new.binding(forSlot: $0.slot) == leftClick }
        return modeKeyUnmoved && hasLeftClick
    }
}
