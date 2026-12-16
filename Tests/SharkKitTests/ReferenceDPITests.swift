import XCTest
@testable import SharkKit

final class ReferenceDPITests: XCTestCase {
    func testRegisterTableMatchesTheReference() throws {
        let reference = try ReferenceDPIVectors.load()

        let table = DPIEncoding.registerTable

        XCTAssertEqual(table, reference.table)
    }

    func testEveryModelIsCovered() throws {
        let reference = try ReferenceDPIVectors.load()

        let slots = Set(reference.slots.keys.compactMap(Int.init))

        XCTAssertEqual(slots, Set(KnownModel.all.map(\.slot)))
    }

    func testWrittenStageBytesMatchTheReferenceForEveryOfferedDPI() throws {
        let reference = try ReferenceDPIVectors.load()
        let blank = blankDPIReport()

        for model in KnownModel.all {
            let encoding = model.dpiEncoding
            let rows = try XCTUnwrap(reference.slots[String(model.slot)])
            var draft = DPIDraft(try XCTUnwrap(DPISettings(report: blank, encoding: encoding)), encoding: encoding)
            var checked = 0

            for row in rows where encoding.values.contains(row.dpi) {
                draft.stages[0].dpi = row.dpi
                let report = try XCTUnwrap(draft.writeReport(basedOn: blank, encoding: encoding))

                let context = "slot \(model.slot), \(row.dpi) DPI"
                XCTAssertEqual(report[8], row.low, context)
                XCTAssertEqual(report[16], row.high, context)
                if let flagA = row.flagA { XCTAssertEqual(Int(report[6] & 1), flagA, context) }
                if let flagB = row.flagB { XCTAssertEqual(Int(report[7] & 1), flagB, context) }
                checked += 1
            }
            XCTAssertEqual(checked, encoding.values.count, "slot \(model.slot): every offered value has a reference row")
        }
    }

    func testPositionsNotOfferedStoreTheSameBytesAsOneThatIs() throws {
        let reference = try ReferenceDPIVectors.load()

        for model in KnownModel.all {
            let rows = try XCTUnwrap(reference.slots[String(model.slot)])
            let offered = Set(model.dpiEncoding.values)

            let offeredBytes = Set(rows.filter { offered.contains($0.dpi) }.map(\.storedBytes))
            let skipped = rows.filter { !offered.contains($0.dpi) && $0.position != 301 }

            for row in skipped {
                XCTAssertTrue(
                    offeredBytes.contains(row.storedBytes),
                    "slot \(model.slot): \(row.dpi) DPI is left out but is not a duplicate"
                )
            }
        }
    }

    func testReferenceBytesDecodeToADPIForEveryPosition() throws {
        let reference = try ReferenceDPIVectors.load()

        for model in KnownModel.all {
            for row in try XCTUnwrap(reference.slots[String(model.slot)]) {
                let stored = DPIEncoding.Stored(low: row.low, high: row.high, flagA: row.flagA == 1, flagB: row.flagB == 1)

                let decoded = model.dpiEncoding.decode(stored)

                XCTAssertNotNil(decoded, "slot \(model.slot), position \(row.position)")
            }
        }
    }

    func testUnreliablePositionIsNotOfferedAndReadsAsTheOneBelow() throws {
        let reference = try ReferenceDPIVectors.load()
        let models = [4, 7, 9, 10, 11, 14, 15, 16, 17, 18].map(model(slot:))

        for model in models {
            let row = try XCTUnwrap(reference.slots[String(model.slot)]?.first { $0.position == 301 })
            let stored = DPIEncoding.Stored(low: row.low, high: row.high, flagA: row.flagA == 1, flagB: row.flagB == 1)

            let decoded = model.dpiEncoding.decode(stored)

            XCTAssertFalse(model.dpiEncoding.values.contains(row.dpi), model.name)
            XCTAssertEqual(decoded, 20000, model.name)
        }
    }

    func testMaximumDPIMatchesTheReference() throws {
        let reference = try ReferenceDPIVectors.load()

        for model in KnownModel.all {
            let rows = try XCTUnwrap(reference.slots[String(model.slot)])

            let maximum = model.maximumDPI

            XCTAssertEqual(maximum, rows.map(\.dpi).max(), "slot \(model.slot)")
        }
    }
}
