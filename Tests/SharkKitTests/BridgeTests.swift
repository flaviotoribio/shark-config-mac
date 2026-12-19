import XCTest
@testable import SharkKit

final class BridgeTests: XCTestCase {
    private func mouse(onBluetooth: Bool = true) -> SimulatedMouse {
        var behavior = SimulatedMouse.Behavior(answers: SimulatedMouse.everyReport)
        behavior.timeScale = 0
        behavior.isOnBluetooth = onBluetooth
        return SimulatedMouse(model: Captured.model, behavior: behavior, reports: Sample.reports)
    }

    /// The app's side holding `mouse`, and the tool's side reaching it through the app
    private func bridge(to mouse: SimulatedMouse) -> (app: MouseMonitor, tool: MouseMonitor) {
        let app = MouseMonitor()
        app.attach(mouse)
        let tool = MouseMonitor()
        if case .mice(let mice, _) = app.answer(.mice) {
            tool.attach(remote: mice, through: { app.answer($0) }, timeScale: 0)
        }
        return (app, tool)
    }

    func testToolReadsAMouseThroughTheApp() throws {
        let simulated = mouse()
        let (app, tool) = bridge(to: simulated)

        let connection = try XCTUnwrap(tool.connected.first)
        let raw = connection.readAll(for: simulated.model)

        XCTAssertEqual(connection.transport, .bluetooth)
        XCTAssertEqual(connection.name, app.connected.first?.name)
        XCTAssertEqual(Set(raw.keys), [.version, .polling, .lighting, .dpi, .buttons])
        XCTAssertEqual(raw[.dpi], Sample.reports[.dpi])
    }

    func testToolChangeThroughTheAppIsStoredInTheMouse() throws {
        let simulated = mouse()
        let (app, tool) = bridge(to: simulated)
        var report = Captured.dpi
        report[24] = 0x02
        Checksum.write(into: &report, at: 50)

        let stored = try XCTUnwrap(tool.connected.first).apply(report, as: .dpi)

        XCTAssertEqual(stored, report)
        XCTAssertEqual(simulated.report(.dpi), report)
        withExtendedLifetime(app) {}
    }

    func testAppRefusesWhatItWouldNotSendItself() throws {
        let simulated = mouse()
        let (app, _) = bridge(to: simulated)
        let id = try XCTUnwrap(app.connected.first?.bridgeID)
        let polling = try XCTUnwrap(Sample.reports[.polling])
        let unknown: [UInt8] = [0x10, 0x08, 0, 0, 0, 0, 0, 0]
        let cutShort = Array(Captured.dpi.dropLast())

        let replies = [polling, unknown, cutShort].map { app.answer(.send(mouse: id, report: $0)) }
            + [app.answer(.query(mouse: id, request: [0xa2, 0x08, 0, 0, 0, 0, 0, 0]))]

        XCTAssertEqual(replies, Array(repeating: .refused, count: 4))
    }

    func testRequestForAMouseTheAppDoesNotHoldIsRefused() {
        let (app, _) = bridge(to: mouse())

        let reply = app.answer(.send(mouse: "another", report: Captured.dpi))

        XCTAssertEqual(reply, .refused)
    }

    func testToolReadsAndChangesAMouseOnItsCableThroughTheApp() throws {
        let simulated = mouse(onBluetooth: false)
        let (app, tool) = bridge(to: simulated)
        var report = Captured.dpi
        report[24] = 0x02
        Checksum.write(into: &report, at: 50)

        let connection = try XCTUnwrap(tool.connected.first)
        let raw = connection.readAll(for: simulated.model)
        let stored = try connection.apply(report, as: .dpi)

        XCTAssertEqual(connection.transport, .cable)
        XCTAssertEqual(raw[.profiles], Sample.reports[.profiles])
        XCTAssertEqual(stored, report)
        XCTAssertEqual(simulated.report(.dpi), report)
        withExtendedLifetime(app) {}
    }

    func testForbiddenReportsAreRefusedOnTheCableToo() throws {
        let (app, _) = bridge(to: mouse(onBluetooth: false))
        let id = try XCTUnwrap(app.connected.first?.bridgeID)
        let bootloader: [UInt8] = [0x10, 0x08, 0, 0, 0, 0, 0, 0]
        let askingForIt: [UInt8] = [0xa0, 0x10, 0, 0, 0, 0, 0, 0]

        let replies = [
            app.answer(.send(mouse: id, report: bootloader)),
            app.answer(.send(mouse: id, report: askingForIt)),
            app.answer(.get(mouse: id, id: 0x07, length: 8)),
            app.answer(.get(mouse: id, id: 0x10, length: 8)),
        ]

        XCTAssertEqual(replies, Array(repeating: .refused, count: 4))
    }

    func testAppWaitsWhileTheToolHasAnExchangeGoing() throws {
        let (app, _) = bridge(to: mouse(onBluetooth: false))
        let connection = try XCTUnwrap(app.connected.first)
        let id = try XCTUnwrap(connection.bridgeID)
        let appHasRead = expectation(description: "the app's own read")
        var order: [String] = []
        let lock = NSLock()

        _ = app.answer(.hold(mouse: id))
        DispatchQueue.global().async {
            _ = connection.readReport(.dpi)
            lock.withLock { order.append("app") }
            appHasRead.fulfill()
        }
        Thread.sleep(forTimeInterval: 0.05)
        lock.withLock { order.append("tool") }
        _ = app.answer(.release(mouse: id))
        wait(for: [appHasRead], timeout: 2)

        XCTAssertEqual(order, ["tool", "app"])
    }

    func testToolThatJustArrivedIsNotHandedAnOlderStatusReply() {
        var ledger = BridgeLedger()
        let battery: [UInt8] = [0x10, 0x40, 0x01, 0x0a]
        let accepted: [UInt8] = [0x10, 0x50, 0x00, 0x04]
        ledger.record(battery, from: "mouse")
        ledger.record(accepted, from: "mouse")

        let onArrival = ledger.events(from: "mouse", after: nil)
        let afterTheFirst = ledger.events(from: "mouse", after: 1)

        XCTAssertEqual(onArrival, .events([battery], latest: 2))
        XCTAssertEqual(afterTheFirst, .events([accepted], latest: 2))
    }

    func testMessagesSurviveTheirEncoding() throws {
        let simulated = mouse()
        let (app, _) = bridge(to: simulated)
        let requests: [BridgeRequest] = [.mice, .send(mouse: "a", report: [4, 56]), .query(mouse: "a", request: [0xa0]), .events(mouse: "a", after: nil)]
        let replies: [BridgeReply] = [app.answer(.mice), .sent(0), .answer(nil), .answer([1]), .events([[1, 2]], latest: 3), .refused]

        let decodedRequests = try requests.map { try JSONDecoder().decode(BridgeRequest.self, from: JSONEncoder().encode($0)) }
        let decodedReplies = try replies.map { try JSONDecoder().decode(BridgeReply.self, from: JSONEncoder().encode($0)) }

        XCTAssertEqual(decodedRequests, requests)
        XCTAssertEqual(decodedReplies, replies)
    }
}
