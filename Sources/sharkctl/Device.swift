import Foundation
import SharkKit

/// The mouse or dongle in use, reached through the app, and what its status reports have told so far
final class Device {
    /// Battery level and model of the mouse in use, as its status reports bring them in
    private final class Status {
        /// Reports arrive from every connected mouse, from before the one in use is settled
        private var levels: [ObjectIdentifier: Battery] = [:]
        private var models: [ObjectIdentifier: UInt8] = [:]
        var source: ObjectIdentifier?

        var battery: Battery? { source.flatMap { levels[$0] } }
        var modelID: UInt8? { source.flatMap { models[$0] } }

        func record(_ event: MouseEvent, modelID: UInt8, from connection: MouseConnection) {
            let id = ObjectIdentifier(connection)
            // An event may carry a byte that names no model; the one already known stands
            if models[id] == nil || KnownModel.with(id: modelID) != nil { models[id] = modelID }
            if case .battery(let level) = event { levels[id] = level }
        }
    }

    let mouse: MouseConnection
    private let monitor = MouseMonitor()
    private let status = Status()

    /// `choice` is a mouse's number or ID in the list; without one, the first is used
    init(choice: String? = nil) throws {
        monitor.onEvent = { [status] connection, modelID, event in
            status.record(event, modelID: modelID, from: connection)
        }
        let mice = try AppBridge.attachMice(to: monitor, waitingForAll: choice != nil)
        guard let choice else {
            guard let mouse = mice.first else { throw MouseError.notFound }
            self.mouse = mouse
            status.source = ObjectIdentifier(mouse)
            return
        }
        guard let index = Device.index(of: choice, among: mice.map(\.details.shortID)) else { throw ToolError.noSuchMouse(choice) }
        mouse = mice[index]
        status.source = ObjectIdentifier(mouse)
    }

    /// An ID is looked for first: one made of digits alone could pass for a number
    static func index(of choice: String, among ids: [String]) -> Int? {
        if let index = ids.firstIndex(of: choice) { return ids.lastIndex(of: choice) == index ? index : nil }
        guard let number = Int(choice), ids.indices.contains(number - 1) else { return nil }
        return number - 1
    }

    static func printMice() throws {
        let monitor = MouseMonitor()
        let mice = try AppBridge.attachMice(to: monitor, waitingForAll: true)
        if mice.isEmpty { return printError("No mouse is connected.") }
        for (index, mouse) in mice.enumerated() {
            let name = mouse.modelFromProductID?.displayName ?? mouse.name
            print(Output.row(String(index + 1), [mouse.details.shortID, name, mouse.transport.name].joined(separator: ", ")))
        }
    }

    /// The battery report arrives about every 2 seconds
    func battery() -> Battery? {
        wait(upTo: 5) { status.battery != nil }
        return status.battery
    }

    /// The model byte of the status reports, if any has arrived
    var reportedModelID: UInt8? { status.modelID }

    /// By cable the USB product ID names the model. Behind the dongle it is only known once the
    /// mouse sends a status report. `chosen` settles it where the mouse cannot say which of
    /// several models it is
    func identifyModel(chosen: String? = nil) throws -> KnownModel {
        let base = try baseModel()
        if let model = mouse.identify(base) { return model }
        guard let model = base.candidates.first(where: { Device.keyword(for: $0) == chosen }) else {
            throw ToolError.ambiguousModel(base.candidates)
        }
        return model
    }

    private func baseModel() throws -> KnownModel {
        if let model = mouse.modelFromProductID { return model }
        wait(upTo: 6) { status.modelID != nil }
        guard let id = status.modelID else { throw ToolError.noMouseBehindDongle }
        guard let model = KnownModel.with(id: id) else { throw ToolError.unknownModel(id) }
        return model
    }

    /// A model's name as typed after --model: its first word, in lowercase
    static func keyword(for model: KnownModel) -> String {
        model.name.split(separator: " ").first.map { $0.lowercased() } ?? ""
    }
}

/// Runs the main run loop, which is where device and status callbacks arrive
func spin(_ seconds: TimeInterval) {
    RunLoop.main.run(until: Date().addingTimeInterval(seconds))
}

func wait(upTo timeout: TimeInterval, until condition: () -> Bool) {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition() && Date() < deadline { spin(0.2) }
}

// MARK: - Commands that need no settings read

extension Device {
    func printBattery() {
        guard let battery = battery()?.connected(byCable: mouse.isWired) else { return printRow("Battery", "no report received") }
        let state = battery.isCharging ? "charging" : battery.isFull ? "fully charged" : "on battery"
        printRow("Battery", "\(battery.percent)%, \(state)")
    }

    func printBatteryAndModel() {
        printBattery()
        guard let id = reportedModelID else { return }
        let name = KnownModel.with(id: id).map { mouse.identify($0)?.displayName ?? $0.displayName } ?? "unknown"
        printRow("Model", name)
        printRow("Model ID", hexString([id]))
    }

    func reconnect() throws {
        if mouse.transport == .bluetooth { throw ToolError.notOverBluetooth }
        try mouse.reconnect()
        printRow("Reconnected", mouse.name)
    }
}
