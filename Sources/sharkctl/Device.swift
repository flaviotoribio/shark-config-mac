import Foundation
import SharkKit

/// The mouse or dongle found on USB or, through the app, on Bluetooth, and what its status reports have told so far
final class Device {
    /// Battery level and model, as the status reports bring them in
    private final class Status {
        var battery: Battery?
        var modelID: UInt8?
    }

    let mouse: MouseConnection
    private let monitor = MouseMonitor()
    private let status = Status()

    /// `choice` is a mouse's number or ID in the list; without one, the first is used
    init(choice: String? = nil) throws {
        monitor.onEvent = { [status] _, modelID, event in
            // An event may carry a byte that names no model; the one already known stands
            if status.modelID == nil || KnownModel.with(id: modelID) != nil { status.modelID = modelID }
            if case .battery(let level) = event { status.battery = level }
        }
        let mice = try Device.mice(on: monitor, includingBluetooth: choice != nil)
        guard let choice else {
            guard let mouse = mice.first else { throw MouseError.notFound }
            self.mouse = mouse
            return
        }
        guard let index = Device.index(of: choice, among: mice.map(\.details.shortID)) else { throw ToolError.noSuchMouse(choice) }
        mouse = mice[index]
    }

    /// The connected mice, in the order they are numbered: by cable, on Bluetooth, then the
    /// dongle. With a mouse on its cable the app is only asked about Bluetooth when it matters
    private static func mice(on monitor: MouseMonitor, includingBluetooth: Bool) throws -> [MouseConnection] {
        try monitor.start()
        // Devices already plugged in are announced on the run loop
        spin(0.3)
        if includingBluetooth || monitor.connected.first?.isWired != true { AppBridge.attachMice(to: monitor) }
        return monitor.connected
    }

    /// An ID is looked for first: one made of digits alone could pass for a number
    static func index(of choice: String, among ids: [String]) -> Int? {
        if let index = ids.firstIndex(of: choice) { return ids.lastIndex(of: choice) == index ? index : nil }
        guard let number = Int(choice), ids.indices.contains(number - 1) else { return nil }
        return number - 1
    }

    static func printMice() throws {
        let monitor = MouseMonitor()
        let mice = try mice(on: monitor, includingBluetooth: true)
        if mice.isEmpty { return print("No mouse is connected.") }
        for (index, mouse) in mice.enumerated() {
            let name = mouse.modelFromProductID?.displayName ?? mouse.name
            print("\(index + 1)  \(mouse.details.shortID)  \(name) (\(mouse.transport.name))")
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
        printRow("Battery", "\(battery.percent)% (\(state))")
    }

    func printBatteryAndModel() {
        printBattery()
        guard let id = reportedModelID else { return }
        let name = KnownModel.with(id: id).map { mouse.identify($0)?.displayName ?? $0.displayName } ?? "unknown"
        printRow("Model", "\(name) (id \(hexString([id])))")
    }

    func reconnect() throws {
        try mouse.reconnect()
        print("Reconnected \(mouse.name).")
    }
}
