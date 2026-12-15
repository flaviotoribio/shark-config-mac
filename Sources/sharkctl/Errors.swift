import Foundation
import SharkKit

/// The command line could not be understood; the usage text is shown
struct UsageError: Error {}

enum ToolError: LocalizedError {
    case noMouseBehindDongle
    case unknownModel(UInt8)
    case missingReport(ReportKey)
    case invalid(String)

    var errorDescription: String? {
        switch self {
        case .noMouseBehindDongle:
            "The dongle is plugged in but no mouse reported through it. Turn the mouse on in 2.4G mode."
        case .unknownModel(let id):
            "This mouse (model id \(hexString([id]))) is not one this tool knows."
        case .missingReport(let key):
            "The mouse returned no usable \(key.rawValue) report."
        case .invalid(let what):
            "Not a valid value: \(what)."
        }
    }
}
