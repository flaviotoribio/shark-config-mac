import XCTest
@testable import SharkKit

final class SensorOptionsTests: XCTestCase {
    func testDecodesACapturedR1Report() throws {
        let report = Captured.dpi

        let options = try XCTUnwrap(SensorOptions(report: report, layout: .plain))

        XCTAssertEqual(options, SensorOptions(angleSnap: false, rippleControl: true))
    }

    func testPlainLayoutWritesOneByteEach() throws {
        let options = SensorOptions(angleSnap: true, rippleControl: false)

        let report = try XCTUnwrap(options.writeReport(basedOn: Captured.dpi, layout: .plain))

        XCTAssertEqual([report[3], report[4]], [1, 0])
        let changed = report.indices.filter { report[$0] != Captured.dpi[$0] }
        XCTAssertEqual(changed, [3, 4])  // +1 and -1: the checksum happens to stay the same
        XCTAssertTrue(ReadSpec.dpi.isPlausible(report))
    }

    func testPlainWithMotionSyncRepeatsAngleSnap() throws {
        let options = SensorOptions(angleSnap: true, rippleControl: true, motionSync: true)

        let report = try XCTUnwrap(options.writeReport(basedOn: blankDPIReport(), layout: .plainWithMotionSync))

        XCTAssertEqual([report[3], report[4], report[6], report[7]], [1, 1, 1, 1])
    }

    func testSeparateLayoutUsesFourBytes() throws {
        let options = SensorOptions(
            angleSnap: true,
            rippleControl: false,
            motionSync: true,
            liftOffDistance: .twoMillimeters
        )

        let report = try XCTUnwrap(options.writeReport(basedOn: blankDPIReport(), layout: .separate))

        XCTAssertEqual([report[3], report[4], report[6], report[7]], [1, 0, 1, 1])
    }

    func testPackedLayoutPutsTwoOptionsInEachByte() throws {
        let options = SensorOptions(
            angleSnap: true,
            rippleControl: true,
            motionSync: false,
            liftOffDistance: .pointSevenMillimeters
        )

        let report = try XCTUnwrap(options.writeReport(basedOn: blankDPIReport(), layout: .packed))

        XCTAssertEqual([report[3], report[4]], [0x21, 0x10])
    }

    func testEveryLayoutReadsBackWhatItWrote() throws {
        let cases: [(SensorLayout, SensorOptions)] = [
            (.plain, SensorOptions(angleSnap: true, rippleControl: true)),
            (.plainWithMotionSync, SensorOptions(angleSnap: false, rippleControl: true, motionSync: true)),
            (.separate, SensorOptions(angleSnap: true, rippleControl: false, motionSync: true, liftOffDistance: .oneMillimeter)),
            (.packed, SensorOptions(angleSnap: false, rippleControl: true, motionSync: true, liftOffDistance: .twoMillimeters)),
        ]

        for (layout, options) in cases {
            let report = try XCTUnwrap(options.writeReport(basedOn: blankDPIReport(), layout: layout))
            let decoded = SensorOptions(report: report, layout: layout)

            XCTAssertEqual(decoded, options, "\(layout)")
            XCTAssertTrue(ReadSpec.dpi.isPlausible(report), "\(layout)")
        }
    }

    func testUnknownLiftOffValueIsKeptWhenWriting() throws {
        let original = blankDPIReport { $0[3] = 0x50 }
        var options = try XCTUnwrap(SensorOptions(report: original, layout: .packed))
        options.rippleControl = true

        let report = try XCTUnwrap(options.writeReport(basedOn: original, layout: .packed))

        XCTAssertNil(options.liftOffDistance)
        XCTAssertEqual(report[3], 0x51)
    }

    func testStageDataIsLeftAlone() throws {
        let options = SensorOptions(angleSnap: true, rippleControl: true)

        let report = try XCTUnwrap(options.writeReport(basedOn: Captured.dpi, layout: .plain))

        XCTAssertEqual(Array(report[5..<50]), Array(Captured.dpi[5..<50]))
    }

    func testReportOfAnotherKindIsRefused() {
        let options = SensorOptions(angleSnap: true, rippleControl: true)

        let report = options.writeReport(basedOn: Captured.lighting, layout: .plain)

        XCTAssertNil(report)
    }
}
