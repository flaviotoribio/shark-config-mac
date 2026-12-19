import Foundation
import SharkKit

extension Tool {
    func saveBackup(to path: String) throws {
        let contents = try mouse.readForBackup(for: model)
        let backup = Backup(
            model: model,
            deviceName: mouse.name,
            firmware: mouse.firmware(from: MouseSettings(raw: raw, model: model))?.text ?? "",
            savedAt: Date(),
            profileSettings: contents.profiles[1]?[.profiles].flatMap(ProfileSettings.init(report:)),
            profiles: contents.profiles,
            macros: contents.macros
        )
        try backup.data().write(to: URL(fileURLWithPath: path), options: .atomic)
        printRow("Saved", path)
        printRow("Profiles", String(contents.profiles.count))
        printRow("Macros", String(contents.macros.count))
    }

    func restoreBackup(from path: String) throws {
        let backup = try Backup(data: Data(contentsOf: URL(fileURLWithPath: path)))
        let current = mouse.readEverything(for: model).profiles
        let plan = try backup.restorePlan(on: model, current: current, profileInUse: profile)
        try mouse.restore(plan, for: model)
        printRow("Restored reports", String(plan.writes.count))
        printRow("Restored macro reports", String(plan.macros.count))
        if plan.gameMode != nil { printError("Game Mode is a setting of the computer; restore it from the app.") }
    }
}
