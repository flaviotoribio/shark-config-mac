import Foundation
import XCTest
@testable import SharkKit

/// Reports captured from a real R1, as byte arrays
enum Captured {
    static let model = Sample.model
    static let encoding = model.dpiEncoding
    static let layout = model.buttonLayout
    static let polling = Sample.reports[.polling]!
    static let lighting = Sample.reports[.lighting]!
    static let dpi = Sample.reports[.dpi]!
    static let buttons = Sample.reports[.buttons]!
    static let profiles = Sample.reports[.profiles]!
}

/// A DPI report with every stage and option zeroed and a valid checksum:
/// a blank page for tests that look at single bytes
func blankDPIReport(changing change: (inout [UInt8]) -> Void = { _ in }) -> [UInt8] {
    var report = [UInt8](repeating: 0, count: ReadSpec.dpi.length)
    ReadSpec.dpi.stampHeader(on: &report)
    report[5] = 0x01   // one stage on
    report[24] = 0x01  // stage 1 in use
    change(&report)
    Checksum.write(into: &report, at: 50)
    return report
}

/// The error a throwing call ends with, or nil if it returns
func thrownError<T>(_ call: () throws -> T) -> Error? {
    do {
        _ = try call()
        return nil
    } catch {
        return error
    }
}

func model(slot: Int) -> KnownModel {
    KnownModel.all.first { $0.slot == slot }!
}

/// The bytes each model stores for each DPI slider position
struct ReferenceDPIVectors: Decodable {
    struct Row: Decodable {
        let position, dpi: Int
        let low, high: UInt8
        /// The stage's bit in report bytes 6 and 7; nil where the byte holds something else
        let flagA, flagB: Int?

        init(from decoder: Decoder) throws {
            var values = try decoder.unkeyedContainer()
            position = try values.decode(Int.self)
            dpi = try values.decode(Int.self)
            low = try values.decode(UInt8.self)
            high = try values.decode(UInt8.self)
            flagA = try values.decode(Int?.self)
            flagB = try values.decode(Int?.self)
        }

        /// The four values as one comparable key; a missing flag counts as zero
        var storedBytes: [Int] { [Int(low), Int(high), flagA ?? 0, flagB ?? 0] }
    }

    let table: [UInt8]
    let slots: [String: [Row]]

    static func load() throws -> ReferenceDPIVectors {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "reference-dpi", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode(ReferenceDPIVectors.self, from: Data(contentsOf: url))
    }
}
