import SharkKit

extension Tool {
    func setPolling(hertz: Int, forReceiver: Bool) throws {
        let original = try report(.polling)
        guard let current = Polling(report: original, scheme: model.polling) else {
            throw ToolError.missingReport(.polling)
        }
        let isOffered = forReceiver || model.pollingRates(isWired: mouse.isWired).contains(hertz)
        let new = forReceiver ? current.writeReport(receiverHertz: hertz) : current.writeReport(hertz: hertz)
        guard let new, isOffered else {
            let offered = forReceiver ? model.polling.receiverRates : model.pollingRates(isWired: mouse.isWired)
            let list = offered.isEmpty ? "no such setting" : offered.map(String.init).joined(separator: ", ")
            throw ToolError.invalid("\(hertz) Hz; this model offers \(list)")
        }
        try apply(new, replacing: original, as: .polling)
        printRow("Polling rate", "\(hertz) Hz")
    }

    func setDPI(stage: Int, to dpi: Int) throws {
        try writeDPI { draft in
            guard (1...draft.stageCount).contains(stage) else {
                throw ToolError.invalid("stage \(stage); the mouse has \(draft.stageCount) stages turned on")
            }
            draft.stages[stage - 1].dpi = model.dpiEncoding.nearest(dpi)
        }
    }

    func rewriteDPI() throws {
        try writeDPI { _ in }
    }

    private func writeDPI(changing change: (inout DPIDraft) throws -> Void) throws {
        let encoding = model.dpiEncoding
        let original = try report(.dpi)
        guard let current = DPISettings(report: original, encoding: encoding) else {
            throw ToolError.missingReport(.dpi)
        }
        var draft = DPIDraft(current, encoding: encoding)
        try change(&draft)
        guard let new = draft.writeReport(basedOn: original, encoding: encoding) else {
            throw ToolError.invalid("these DPI stages")
        }
        let readBack = try apply(new, replacing: original, as: .dpi)
        let stages = DPISettings(report: readBack, encoding: encoding)?.stages.filter(\.isEnabled) ?? []
        let values = stages.map { $0.dpi.map(String.init) ?? "unknown" }
        printRow("DPI stages", values.joined(separator: ", "))
    }

    func setPower(sleepSteps: Int, deepSleepMinutes: Int, debounceSteps: Int) throws {
        let original = try report(.lighting)
        guard let lighting = Lighting(report: original, sleepStepSeconds: model.sleepStepSeconds) else {
            throw ToolError.missingReport(.lighting)
        }
        var power = PowerSettings(lighting)
        power.sleepSteps = sleepSteps
        power.deepSleepMinutes = deepSleepMinutes
        power.debounceSteps = debounceSteps
        guard let new = power.writeReport(basedOn: original) else { throw ToolError.invalid("these power settings") }
        try apply(new, replacing: original, as: .lighting)
    }

    func setSensor(angleSnap: Bool, rippleControl: Bool) throws {
        let layout = model.sensorLayout
        let original = try report(.dpi)
        guard var options = SensorOptions(report: original, layout: layout, offering: model.liftOffDistances) else {
            throw ToolError.missingReport(.dpi)
        }
        options.angleSnap = angleSnap
        options.rippleControl = rippleControl
        guard let new = options.writeReport(basedOn: original, layout: layout) else {
            throw ToolError.invalid("these sensor options")
        }
        try apply(new, replacing: original, as: .dpi)
    }

    func setProfile(_ number: Int) throws {
        guard var profiles = try ProfileSettings(report: report(.profiles)) else {
            throw ToolError.missingReport(.profiles)
        }
        profiles.current = number
        guard profiles.isValid else { throw ToolError.invalid("profile \(number); the mouse has \(profiles.count)") }
        let readBack = try mouse.apply(profiles)
        printRow("After", hexString(readBack))
    }

    func resetProfile() throws {
        guard let reports = FactoryDefaults.reports(for: model, current: raw, isWired: mouse.isWired) else {
            throw ToolError.missingReport(.dpi)
        }
        for (key, report) in reports {
            _ = try mouse.apply(
                report,
                as: key,
                profile: profile,
                readingBack: readsBack(key),
                isSame: model.holdSameSettings(as: key)
            )
            printRow("Reset", key.rawValue)
        }
    }

    func resetEverything() throws {
        try mouse.resetEverything(for: model)
        printRow("Reset", "every profile")
        printRow("Profile", "1 of 1")
    }
}
