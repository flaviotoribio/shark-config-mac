import Foundation
import SharkKit

private let labelWidth = 15

func printRow(_ label: String, _ value: String) {
    print(label.padding(toLength: labelWidth, withPad: " ", startingAt: 0) + value)
}

func printError(_ message: String) {
    FileHandle.standardError.write(Data("\(message)\n".utf8))
}

func onOff(_ value: Bool) -> String { value ? "on" : "off" }
