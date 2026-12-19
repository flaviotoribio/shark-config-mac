import Foundation
import SharkKit

// Everything the tool prints on standard output is a line of "label: value", so that it can be
// split at the first colon. A list is a label with nothing after it, then one indented line
// for each entry, whose fields are separated by ", ". Notes and errors go to standard error

enum Output {
    static func row(_ label: String, _ value: String) -> String { "\(label): \(value)" }

    static func header(_ label: String) -> String { "\(label):" }

    static func entry(_ key: String, _ fields: [String]) -> String { "  \(key): \(fields.joined(separator: ", "))" }
}

func printRow(_ label: String, _ value: String) {
    print(Output.row(label, value))
}

func printHeader(_ label: String) {
    print(Output.header(label))
}

func printEntry(_ key: String, _ fields: String...) {
    print(Output.entry(key, fields))
}

func printError(_ message: String) {
    FileHandle.standardError.write(Data("\(message)\n".utf8))
}

func onOff(_ value: Bool) -> String { value ? "on" : "off" }
