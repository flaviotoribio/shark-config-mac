import CoreBluetooth
import Foundation
import IOKit

/// One mouse connected over Bluetooth. Only the settings service is used: reports and requests
/// are written to one characteristic, events and answers arrive as notifications on another
final class BluetoothLink: NSObject, MouseLink, CBPeripheralDelegate {
    let peripheral: CBPeripheral
    private(set) var productID = 0
    let transport = MouseTransport.bluetooth
    let timeScale = 1.0
    var name: String { peripheral.name ?? "Bluetooth mouse" }
    /// Called once the mouse has said what it is and is ready to take requests
    var onReady: (() -> Void)?
    /// Called for a device that is not one of these mice
    var onRejected: (() -> Void)?
    var onInput: (([UInt8]) -> Void)?

    private let queue: DispatchQueue
    private let state = NSCondition()
    private var identity: BluetoothIdentity?
    private var extras: BluetoothDetails
    private var writeCharacteristic: CBCharacteristic?
    private var isSubscribed = false
    private var isReady = false
    private var awaitedAnswer: UInt8?
    private var answer: [UInt8]?
    private var writeResult: IOReturn?

    private static let writeTimeout: TimeInterval = 2
    private static let answerTimeout: TimeInterval = 1

    init(peripheral: CBPeripheral, queue: DispatchQueue) {
        self.peripheral = peripheral
        self.queue = queue
        extras = BluetoothDetails(identifier: peripheral.identifier.uuidString)
        super.init()
        peripheral.delegate = self
    }

    var details: DeviceDetails {
        state.withLock {
            DeviceDetails(
                productName: name,
                manufacturer: manufacturer,
                vendorID: identity?.vendorID ?? MouseBluetooth.vendorID,
                productID: productID,
                deviceRelease: identity?.release,
                transport: "Bluetooth",
                bluetooth: extras
            )
        }
    }

    private var manufacturer: String?

    func discover() {
        peripheral.discoverServices(nil)
    }

    func setFeature(_ report: [UInt8]) -> IOReturn {
        state.lock()
        defer { state.unlock() }
        return write(report)
    }

    func getFeature(_ id: UInt8, length: Int) -> (result: IOReturn, report: [UInt8]) {
        (kIOReturnUnsupported, [])
    }

    func reconnect() -> IOReturn { kIOReturnUnsupported }

    func query(_ request: [UInt8]) -> [UInt8]? {
        state.lock()
        defer {
            awaitedAnswer = nil
            state.unlock()
        }
        answer = nil
        awaitedAnswer = request[0]
        guard write(request) == kIOReturnSuccess else { return nil }
        let deadline = Date().addingTimeInterval(Self.answerTimeout)
        while answer == nil, state.wait(until: deadline) {}
        return answer
    }

    /// Call with `state` locked
    private func write(_ bytes: [UInt8]) -> IOReturn {
        guard let writeCharacteristic, isSubscribed else { return kIOReturnNotOpen }
        writeResult = nil
        queue.async { self.peripheral.writeValue(Data(bytes), for: writeCharacteristic, type: .withResponse) }
        let deadline = Date().addingTimeInterval(Self.writeTimeout)
        while writeResult == nil, state.wait(until: deadline) {}
        return writeResult ?? kIOReturnTimeout
    }

    private func checkReady() {
        guard !isReady, let identity, writeCharacteristic != nil, isSubscribed else { return }
        productID = identity.productID
        isReady = true
        state.withLock { extras.largestWrite = peripheral.maximumWriteValueLength(for: .withResponse) }
        peripheral.readRSSI()
        onReady?()
    }

    // MARK: CBPeripheralDelegate

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        let services = peripheral.services ?? []
        guard services.contains(where: { $0.uuid == CBUUID(string: MouseBluetooth.settingsService) }) else {
            onRejected?()
            return
        }
        state.withLock { extras.services = services.map(\.uuid.uuidString) }
        let opened = MouseBluetooth.openedServices.map { CBUUID(string: $0) }
        for service in services where opened.contains(service.uuid) {
            peripheral.discoverCharacteristics(nil, for: service)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didReadRSSI RSSI: NSNumber, error: Error?) {
        if error == nil { state.withLock { extras.signalStrength = RSSI.intValue } }
    }

    private func list(_ service: CBService) {
        let characteristics = (service.characteristics ?? []).map { characteristic in
            let properties: [(CBCharacteristicProperties, String)] = [
                (.read, "read"), (.write, "write"), (.writeWithoutResponse, "write without response"),
                (.notify, "notify"), (.indicate, "indicate"),
            ]
            let allowed = properties.filter { characteristic.properties.contains($0.0) }.map(\.1)
            return "\(characteristic.uuid.uuidString) (\(allowed.joined(separator: ", ")))"
        }
        let line = "\(service.uuid.uuidString): \(characteristics.joined(separator: ", "))"
        state.withLock {
            if let index = extras.services.firstIndex(of: service.uuid.uuidString) { extras.services[index] = line }
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        list(service)
        let readOnce = [
            MouseBluetooth.pnpIDCharacteristic, MouseBluetooth.manufacturerCharacteristic,
            MouseBluetooth.modelNumberCharacteristic, MouseBluetooth.batteryLevelCharacteristic,
        ].map { CBUUID(string: $0) }
        for characteristic in service.characteristics ?? [] {
            switch characteristic.uuid {
            case _ where readOnce.contains(characteristic.uuid):
                peripheral.readValue(for: characteristic)
            case CBUUID(string: MouseBluetooth.notifyCharacteristic):
                peripheral.setNotifyValue(true, for: characteristic)
            case CBUUID(string: MouseBluetooth.writeCharacteristic):
                state.withLock { writeCharacteristic = characteristic }
                checkReady()
            default:
                break
            }
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        state.withLock { isSubscribed = characteristic.isNotifying }
        checkReady()
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        state.withLock {
            writeResult = error == nil ? kIOReturnSuccess : kIOReturnError
            state.broadcast()
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        let bytes = [UInt8](characteristic.value ?? Data())
        switch characteristic.uuid {
        case CBUUID(string: MouseBluetooth.pnpIDCharacteristic):
            guard let identity = BluetoothIdentity(pnpID: bytes), identity.model != nil else {
                onRejected?()
                return
            }
            state.withLock {
                self.identity = identity
                extras.pnpID = bytes
            }
            checkReady()
            return
        case CBUUID(string: MouseBluetooth.manufacturerCharacteristic):
            state.withLock { manufacturer = String(bytes: bytes, encoding: .utf8) }
            return
        case CBUUID(string: MouseBluetooth.modelNumberCharacteristic):
            state.withLock { extras.modelNumber = String(bytes: bytes, encoding: .utf8) }
            return
        case CBUUID(string: MouseBluetooth.batteryLevelCharacteristic):
            state.withLock { extras.batteryLevel = bytes.first.map(Int.init) }
            return
        default:
            break
        }
        let isAnswer = state.withLock {
            guard let awaitedAnswer, bytes.first == awaitedAnswer else { return false }
            answer = bytes
            state.broadcast()
            return true
        }
        if !isAnswer { onInput?(bytes) }
    }
}

/// Finds the mice this Mac is connected to over Bluetooth. It never scans, so a mouse that
/// belongs to another computer nearby is not touched
final class BluetoothWatcher: NSObject, CBCentralManagerDelegate {
    var onFound: ((BluetoothLink) -> Void)?
    var onLost: ((BluetoothLink) -> Void)?
    var onInput: ((BluetoothLink, [UInt8]) -> Void)?

    private let queue = DispatchQueue(label: "mouse.bluetooth")
    private var central: CBCentralManager?
    private var timer: DispatchSourceTimer?
    private var links: [UUID: BluetoothLink] = [:]
    private var ready: Set<UUID> = []
    /// Connected devices that turned out not to be one of these mice
    private var rejected: Set<UUID> = []

    private var looks = 0
    /// A mouse may be missing from the first look right after another program let go of it
    private var hasLooked: Bool { looks >= 2 }

    /// False while a look for connected mice is still to come or one of them is being attached
    var isSettled: Bool {
        queue.sync {
            guard let central else { return true }
            switch central.state {
            case .unknown, .resetting: return false
            case .poweredOn: return hasLooked && links.keys.allSatisfy(ready.contains)
            default: return true
            }
        }
    }

    private static let lookInterval: TimeInterval = 3
    private static let secondLook: TimeInterval = 0.5
    private static let attachTimeout: TimeInterval = 5

    /// macOS asks the user to allow Bluetooth the first time
    func start() {
        guard central == nil else { return }
        central = CBCentralManager(delegate: self, queue: queue)
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central.state == .poweredOn else {
            timer?.cancel()
            timer = nil
            for id in Array(links.keys) { drop(id) }
            return
        }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: Self.lookInterval)
        queue.asyncAfter(deadline: .now() + Self.secondLook) { [weak self] in self?.look() }
        timer.setEventHandler { [weak self] in self?.look() }
        timer.resume()
        self.timer = timer
    }

    private func look() {
        guard let central else { return }
        let connected = central.retrieveConnectedPeripherals(withServices: [CBUUID(string: MouseBluetooth.settingsService)])
        rejected.formIntersection(connected.map(\.identifier))
        defer { looks += 1 }
        for peripheral in connected where links[peripheral.identifier] == nil && !rejected.contains(peripheral.identifier) {
            let id = peripheral.identifier
            let link = BluetoothLink(peripheral: peripheral, queue: queue)
            link.onReady = { [weak self, weak link] in
                guard let self, let link else { return }
                self.ready.insert(id)
                self.onFound?(link)
            }
            link.onRejected = { [weak self] in
                self?.rejected.insert(id)
                self?.drop(id)
            }
            link.onInput = { [weak self, weak link] bytes in
                guard let self, let link else { return }
                self.onInput?(link, bytes)
            }
            links[id] = link
            central.connect(peripheral)
            // A mouse that left before it was attached must not be picked up later, wherever it turns up
            queue.asyncAfter(deadline: .now() + Self.attachTimeout) { [weak self] in
                guard let self, self.links[id] === link, !self.ready.contains(id) else { return }
                self.drop(id)
            }
        }
    }

    private func drop(_ id: UUID) {
        guard let link = links.removeValue(forKey: id) else { return }
        central?.cancelPeripheralConnection(link.peripheral)
        if ready.remove(id) != nil { onLost?(link) }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        links[peripheral.identifier]?.discover()
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        drop(peripheral.identifier)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        drop(peripheral.identifier)
    }
}
