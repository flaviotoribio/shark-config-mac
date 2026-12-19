// sharkctl: read and change an Attack Shark mouse from the terminal
//
// Every change is read back from the mouse, or confirmed by its status reply, before the tool
// reports success. Don't run it while the app is reading the same mouse: the two would mix up
// each other's answers

import Foundation
import SharkKit

func run(_ invocation: Invocation) throws {
    if invocation.command == .help { return print(Usage.text) }
    if invocation.command == .version { return print("sharkctl \(ReleaseVersion.current)") }
    if invocation.command == .list { return try Device.printMice() }
    let device = try Device(choice: invocation.mouse)
    switch invocation.command {
    case .battery: device.printBatteryAndModel()
    case .reconnect: try device.reconnect()
    default: try Tool(device: device, profile: invocation.profile, model: invocation.model).run(invocation.command)
    }
}

do {
    try run(Invocation(arguments: Array(CommandLine.arguments.dropFirst())))
} catch is UsageError {
    printError(Usage.text)
    exit(2)
} catch {
    printError("sharkctl: \(error.localizedDescription)")
    exit(1)
}
