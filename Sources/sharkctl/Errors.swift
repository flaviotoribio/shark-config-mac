import Foundation
import SharkKit

/// The command line could not be understood; the usage text is shown
struct UsageError: Error {}

enum ToolError: LocalizedError {
    case noMouseBehindDongle
    case unknownModel(UInt8)
    case ambiguousModel([KnownModel])
    case missingReport(ReportKey)
    case invalid(String)
    case noSuchMouse(String)

    var errorDescription: String? {
        switch self {
        case .noMouseBehindDongle:
            "The dongle is plugged in but no mouse reported through it. Turn the mouse on in 2.4G mode."
        case .unknownModel(let id):
            "This mouse (model id \(hexString([id]))) is not one this tool knows."
        case .ambiguousModel(let candidates):
            "The mouse did not return its version report, which is what tells these models apart: "
                + candidates.map(\.displayName).joined(separator: ", ")
                + ". Say which it is with --model \(candidates.map(Device.keyword).joined(separator: ", --model "))."
        case .missingReport(let key):
            "The mouse returned no usable \(key.rawValue) report."
        case .noSuchMouse(let choice):
            "No connected mouse has the number or id \(choice). Run \"sharkctl list\" to see them."
        case .invalid(let what):
            "Not a valid value: \(what)."
        }
    }
}
