import AppKit
import SharkKit
import SwiftUI

@MainActor
final class MouseModel: ObservableObject {
    enum Phase: Equatable {
        case searching
        /// The dongle is plugged in but no mouse has reported through it yet
        case waitingForMouse
        /// A mouse the app recognizes but cannot configure; only the battery is shown
        case unsupported
        /// The mouse could be one of several models and did not say which
        case choosingModel
        case reading
        case ready
        case failed(String)
    }

    @Published private(set) var phase: Phase = .searching {
        didSet { if phase != oldValue { DebugLog.shared.note("app: \(phase)") } }
    }
    /// The user answered no when macOS asked whether the app may use Bluetooth
    @Published private(set) var isBluetoothDenied = false
    private var bluetoothAnswerTimer: Timer?
    @Published private(set) var settings: MouseSettings?
    @Published private(set) var raw: RawReports?
    /// The settings reports the mouse did not return. The window shows the model's defaults for
    /// them, then whatever was sent since
    @Published private(set) var assumed: Set<ReportKey> = []
    /// Reports sent that the mouse neither returned nor confirmed
    @Published private(set) var unconfirmed: Set<ReportKey> = []
    /// The models the mouse may be while it has not said which
    @Published private(set) var modelChoices: [KnownModel] = []
    @Published private(set) var battery: Battery?
    /// Set when a mouse on its cable has gone a while without reporting its battery
    @Published private(set) var isBatterySilent = false
    /// Set when the level shown comes from the Bluetooth battery service, not from the mouse's own reports
    @Published private(set) var isBatteryFromService = false
    /// The mice to choose from, for when more than one is connected
    @Published private(set) var mice: [MouseChoice] = []
    @Published private(set) var selectedMouse: MouseChoice.ID?
    /// The mouse the user picked, kept while it stays connected
    private var preferredMouse: MouseChoice.ID?
    /// Dongles that have passed on something from a mouse. A dongle stays plugged in while its
    /// mouse is on Bluetooth or its cable, and is then not offered
    private var heardFrom: Set<ObjectIdentifier> = []

    struct MouseChoice: Identifiable, Equatable {
        let id: ObjectIdentifier
        let title: String
    }

    private let bridge = BridgeHost()
    private var toolChange: Task<Void, Never>?

    /// The tool sends a few reports in a row; the window reads the mouse again once it is done
    private func refreshAfterToolChange() {
        toolChange?.cancel()
        toolChange = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let self, self.hasStarted, self.canRefresh else { return }
            self.refresh()
        }
    }

    func select(mouse id: MouseChoice.ID) {
        preferredMouse = id
        pickMouse()
    }
    @Published private(set) var deviceName = ""
    @Published private(set) var transport = MouseTransport.cable
    var isWired: Bool { transport == .cable }
    @Published private(set) var deviceDetails: DeviceDetails?
    /// Other Attack Shark devices plugged in besides the one in use
    @Published private(set) var otherDevices: [DeviceDetails] = []
    @Published private(set) var knownModel: KnownModel?
    @Published private(set) var unknownModelID: UInt8?
    @Published private(set) var lastRead: Date?
    @Published private(set) var isDemo = false
    /// The simulated mouse in use, when the app was opened to simulate one
    @Published private(set) var simulation: Simulation?
    @Published private(set) var simulatedMouseIsAsleep = false
    private var simulatedMouse: SimulatedMouse?
    @Published private(set) var isWriting = false
    @Published var writeError: String? {
        didSet { if let writeError { DebugLog.shared.note("app: error shown: \(writeError)") } }
    }
    @Published private(set) var isLogging = false
    /// Whether a debug log exists to save, also after logging was switched off
    @Published private(set) var hasLog = false
    @Published var dpiDraft: DPIDraft?

    static let shared = MouseModel()
    let monitor = MouseMonitor()
    private var isServing = false
    private var hasStarted = false
    private var serveError: String?

    /// Starts watching for mice and answering the command-line tool. Neither needs the window
    func serve() {
        guard !isServing else { return }
        isServing = true
        do {
            try monitor.start()
            monitor.startBluetooth()
            bridge.start(answering: monitor) { [weak self] in self?.refreshAfterToolChange() }
        } catch {
            serveError = error.localizedDescription
        }
    }
    private var mouse: MouseConnection?
    private var readNumber = 0
    /// The model the mouse's identifiers name; a variant carries another model's
    private var baseModel: KnownModel?
    /// The user's answer where the mouse could not say which model it is
    private var chosenModel: KnownModel?
    /// What the mouse said it is, kept for a read it leaves unanswered
    private var identifiedModel: KnownModel?
    /// Whether the mouse has returned anything since it was connected
    private var hasAnswered = false
    /// Whether the last read found a mouse that had stopped answering
    private var wentQuiet = false
    /// For each report the mouse can't return: what was last sent
    private var sent: RawReports = [:]
    /// Macros sent to a mouse that cannot report them, by button slot
    private var macrosSent: [Int: Macro] = [:]

    var canRefresh: Bool { mouse != nil && phase != .reading && baseModel != nil }
    var canReconnect: Bool { mouse != nil && !isWriting && !isDemo && transport != .bluetooth }
    var canWrite: Bool { mouse != nil && !isWriting && phase == .ready }
    /// Whether the connection carries changes to this report. Bluetooth carries fewer
    func canChange(_ key: ReportKey) -> Bool { mouse?.canWrite(key) ?? true }
    /// For what rewrites whole profiles: a reset, or restoring a backup
    var canRewrite: Bool { canWrite && ReportKey.allCases.allSatisfy(canChange) }
    private var activeProfile: Int { settings?.profiles?.current ?? 1 }
    private var readsButtons: Bool { knownModel?.readsButtons ?? true }
    /// Whether the mouse answered no read at all
    var firmware: FirmwareVersion? { mouse?.firmware(from: settings) ?? settings?.version }
    var isSilent: Bool { raw != nil && assumed.isSuperset(of: [.polling, .lighting, .dpi]) && settings?.version == nil }

    /// Whether a report was left out by the mouse, as opposed to one its model never returns
    func isMissing(_ key: ReportKey) -> Bool {
        assumed.contains(key) && (key != .buttons || readsButtons)
    }

    private func readsBack(_ key: ReportKey) -> Bool {
        !assumed.contains(key) && (key != .buttons || readsButtons)
    }
    var macroFormat: MacroFormat { knownModel?.macroFormat ?? .standard }

    func canHoldMacro(slot: Int) -> Bool {
        !isDemo && canChange(.macro) && knownModel?.buttonLayout.macroNumber(forSlot: slot) != nil
    }

    var modelName: String {
        if let knownModel { return knownModel.displayName }
        if let unknownModelID { return "Unknown model (id \(hexString([unknownModelID])))" }
        return "Attack Shark mouse"
    }

    /// Replaces the simulated mouse with another one
    func simulate(_ simulation: Simulation) {
        monitor.detachSimulated()
        self.simulation = simulation
        simulatedMouseIsAsleep = false
        let mice = simulation.makeMice()
        simulatedMouse = mice.first
        mice.forEach(monitor.attach)
    }

    func setSimulatedMouseAsleep(_ isAsleep: Bool) {
        simulatedMouse?.isAsleep = isAsleep
        simulatedMouseIsAsleep = isAsleep
    }

    /// `demo` shows data captured from a real mouse instead of talking to a mouse
    /// `simulation` talks to a simulated mouse and leaves real ones alone
    func start(demo: Bool, simulation: Simulation? = nil) {
        guard !hasStarted else { return }
        hasStarted = true
        if demo {
            isDemo = true
            deviceName = Sample.deviceName
            deviceDetails = Sample.details
            knownModel = Sample.model
            show(Sample.reports)
            if case .battery(let level) = MouseEvent(data: Sample.batteryEvent) { battery = level }
            return
        }

        monitor.onConnect = { [weak self] _ in MainActor.assumeIsolated { self?.pickMouse() } }
        monitor.onDisconnect = { [weak self] _ in MainActor.assumeIsolated { self?.pickMouse() } }
        monitor.onEvent = { [weak self] connection, modelID, event in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.heardFrom.insert(ObjectIdentifier(connection)).inserted { self.pickMouse() }
                self.handle(event, modelID: modelID, from: connection)
            }
        }
        if let simulation {
            simulate(simulation)
            return
        }
        serve()
        if let serveError { phase = .failed(serveError) }
        // Mice found while the app ran without its window
        pickMouse()
        // macOS does not say when the user answers its question, or changes the answer later
        bluetoothAnswerTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isBluetoothDenied != MouseMonitor.isBluetoothDenied else { return }
                self.isBluetoothDenied = MouseMonitor.isBluetoothDenied
            }
        }
    }

    /// Uses the mouse the user picked; else one on its cable, then one on Bluetooth, then the dongle
    private func pickMouse() {
        let connected = monitor.connected
        heardFrom.formIntersection(connected.map(ObjectIdentifier.init))
        let offered = connected.filter { $0.transport != .dongle || heardFrom.contains(ObjectIdentifier($0)) }
        let best = offered.first { ObjectIdentifier($0) == preferredMouse } ?? offered.first ?? connected.first
        mice = Self.choices(among: offered)
        selectedMouse = best.map(ObjectIdentifier.init)
        otherDevices = connected.filter { $0 !== best }.map(\.details)
        guard best !== mouse else { return }
        mouse = best
        battery = nil
        isBatterySilent = false
        isBatteryFromService = false
        if let best, best.transport != .dongle {
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(15))
                guard let self, self.mouse === best, self.battery == nil else { return }
                self.showBatteryWithoutReports(of: best)
            }
        }
        unknownModelID = nil
        knownModel = best?.modelFromProductID
        baseModel = knownModel
        chosenModel = nil
        identifiedModel = nil
        hasAnswered = false
        deviceDetails = best?.details
        forgetSettings()
        guard let best else {
            phase = .searching
            return
        }
        deviceName = best.name
        transport = best.transport
        if knownModel != nil {
            refresh()
        } else {
            // Nothing is sent to the dongle until the mouse behind it says what it is
            phase = .waitingForMouse
        }
    }

    /// A mouse that says nothing of its battery may still give a level through the Bluetooth
    /// battery service. By cable there is nothing else to ask
    private func showBatteryWithoutReports(of mouse: MouseConnection) {
        if let level = Battery(serviceLevel: mouse.details.bluetooth?.batteryLevel) {
            battery = level
            isBatteryFromService = true
        } else {
            isBatterySilent = mouse.isWired
        }
    }

    private static func choices(among connections: [MouseConnection]) -> [MouseChoice] {
        var seen: [String: Int] = [:]
        return connections.map { connection in
            let name = connection.modelFromProductID?.displayName ?? "Mouse"
            let title = "\(name) (\(connection.transport.name))"
            seen[title, default: 0] += 1
            let count = seen[title]!
            return MouseChoice(id: ObjectIdentifier(connection), title: count > 1 ? "\(title) \(count)" : title)
        }
    }

    private func identify(_ modelID: UInt8) {
        guard mouse?.modelFromProductID == nil, knownModel?.id != modelID, unknownModelID != modelID else { return }
        // An event may carry a byte that names no model; the model already known stands
        guard knownModel == nil || KnownModel.with(id: modelID) != nil else { return }
        knownModel = KnownModel.with(id: modelID)
        baseModel = knownModel
        chosenModel = nil
        identifiedModel = nil
        hasAnswered = false
        unknownModelID = knownModel == nil ? modelID : nil
        forgetSettings()
        if knownModel != nil {
            refresh()
        } else {
            phase = .unsupported
        }
    }

    private func forgetSettings() {
        sent = [:]
        macrosSent = [:]
        settings = nil
        raw = nil
        assumed = []
        unconfirmed = []
        modelChoices = []
        dpiDraft = nil
        lastRead = nil
        readNumber += 1  // discards a read still in flight
    }

    /// `askingAgain` also retries the reports the mouse left unanswered before
    func refresh(askingAgain: Bool = false) {
        guard let mouse, let base = baseModel else { return }
        // A result is only used if no newer read has started since
        readNumber += 1
        let number = readNumber
        let (chosen, known) = (chosenModel, identifiedModel)
        phase = .reading
        Task {
            let result = await Task.detached { () -> (model: KnownModel, wasIdentified: Bool, raw: RawReports)? in
                if askingAgain { mouse.forgetUnanswered() }
                let identified = mouse.identify(base)
                guard let model = identified ?? known ?? chosen else { return nil }
                mouse.prepare(for: model)
                return (model, identified != nil, mouse.readAll(for: model, profile: mouse.activeProfile()))
            }.value
            guard number == readNumber else { return }
            guard let result else {
                modelChoices = base.candidates
                phase = .choosingModel
                return
            }
            if result.wasIdentified { identifiedModel = result.model }
            if result.model != knownModel { sent = [:] }
            knownModel = result.model
            // A mouse that answered before is asleep or gone, not one that never answers
            if result.raw.isEmpty, hasAnswered {
                settings = nil
                raw = nil
                wentQuiet = true
                phase = .failed(MouseError.stoppedAnswering.localizedDescription)
                return
            }
            wentQuiet = false
            hasAnswered = hasAnswered || !result.raw.isEmpty
            show(result.raw)
        }
    }

    /// Settles which model the mouse is when it could not say so itself
    func choose(_ model: KnownModel) {
        chosenModel = model
        refresh()
    }

    // MARK: Changing settings

    /// Sends one change off the main thread. The window shows the new value
    /// straight away, so controls don't jump back while the change is sent;
    /// afterward it shows what the mouse read back, or the old value again
    /// if the change failed
    private func send(
        _ report: [UInt8]?,
        as key: ReportKey,
        then done: (@MainActor () -> Void)? = nil,
        using change: (@Sendable (MouseConnection) throws -> [UInt8])? = nil
    ) {
        guard let report, let mouse, canWrite, report != raw?[key] || change != nil || assumed.contains(key) else { return }
        let before = raw?[key]
        let profile = activeProfile
        let readsBack = readsBack(key)
        let isSame = knownModel?.holdSameSettings(as: key)
        show(report, for: key)
        isWriting = true
        Task {
            let result = await Task.detached {
                Result {
                    try change?(mouse)
                        ?? mouse.apply(report, as: key, profile: profile, readingBack: readsBack, isSame: isSame)
                }
            }.value
            isWriting = false
            guard mouse === self.mouse else { return }
            switch result {
            case .success(let stored):
                unconfirmed.remove(key)
                show(stored, for: key)
                done?()
            case .failure(MouseError.notConfirmed) where !readsBack:
                // Nothing tells whether the mouse took it, so the window keeps what was sent
                unconfirmed.insert(key)
                done?()
            case .failure(let error):
                if let before { show(before, for: key) }
                writeError = error.localizedDescription
            }
        }
    }

    private func show(_ report: [UInt8], for key: ReportKey) {
        raw?[key] = report
        if assumed.contains(key) { sent[key] = report }
        if let raw, let knownModel { settings = MouseSettings(raw: raw, model: knownModel) }
    }

    func setPollingRate(hertz: Int) {
        send(settings?.polling?.writeReport(hertz: hertz), as: .polling)
    }

    func setReceiverPollingRate(hertz: Int) {
        send(settings?.polling?.writeReport(receiverHertz: hertz), as: .polling)
    }

    var dpiHasChanges: Bool {
        guard let draft = dpiDraft, let current = settings?.dpi, let encoding = knownModel?.dpiEncoding else { return false }
        return draft != DPIDraft(current, encoding: encoding)
    }

    func revertDPI() {
        guard let current = settings?.dpi, let encoding = knownModel?.dpiEncoding else { return dpiDraft = nil }
        dpiDraft = DPIDraft(current, encoding: encoding)
    }

    func applyDPI() {
        guard dpiHasChanges || assumed.contains(.dpi), let original = raw?[.dpi], let encoding = knownModel?.dpiEncoding else { return }
        send(dpiDraft?.writeReport(basedOn: original, encoding: encoding), as: .dpi) { [weak self] in
            self?.revertDPI()
        }
    }

    func setSensor(_ options: SensorOptions) {
        guard let original = raw?[.dpi], let layout = knownModel?.sensorLayout else { return }
        send(options.writeReport(basedOn: original, layout: layout), as: .dpi)
    }

    func setPower(_ power: PowerSettings) {
        guard let original = raw?[.lighting] else { return }
        send(power.writeReport(basedOn: original), as: .lighting)
    }

    func setLightingEffect(_ effect: LightingEffect) {
        guard let original = raw?[.lighting] else { return }
        send(effect.writeReport(basedOn: original), as: .lighting)
    }

    func assign(_ binding: ButtonBinding, toSlot slot: Int) {
        guard let report = buttonReport(assigning: binding, toSlot: slot) else { return }
        send(report, as: .buttons)
    }

    private func buttonReport(assigning binding: ButtonBinding, toSlot slot: Int) -> [UInt8]? {
        guard let original = raw?[.buttons], let layout = knownModel?.buttonLayout else { return nil }
        switch ButtonSettings.writeReport(basedOn: original, assigning: binding, toSlot: slot, layout: layout) {
        case .success(let report):
            return report
        case .failure(.wouldRemoveLastLeftClick):
            writeError = "At least one button has to stay Left Click. Give another button Left Click first."
        case .failure:
            writeError = "This button can't be reassigned."
        }
        return nil
    }

    // MARK: Macros

    /// The macro a button holds: read from the mouse where it can report it, otherwise the one
    /// sent since the mouse was connected
    func storedMacro(forSlot slot: Int) async -> Macro? {
        guard let mouse,
              let model = knownModel,
              let number = model.buttonLayout.macroNumber(forSlot: slot)
        else { return nil }
        let format = model.macroFormat
        guard format.isReadable else { return macrosSent[slot] }
        return await Task.detached {
            (try? mouse.readMacro(number: number, format: format)).flatMap { format.macro(from: $0) }
        }.value
    }

    /// Stores the macro in the mouse, then makes the button play it
    func assign(_ macro: Macro, toSlot slot: Int) {
        guard let model = knownModel,
              let number = model.buttonLayout.macroNumber(forSlot: slot),
              let macroReports = model.macroFormat.reports(for: macro, number: number)
        else {
            writeError = "The macro is empty or too long to store."
            return
        }
        guard let report = buttonReport(assigning: .macro(number: number), toSlot: slot) else { return }
        let profile = activeProfile
        let readsBack = readsBack(.buttons)
        let format = model.macroFormat
        send(report, as: .buttons, then: { [weak self] in self?.macrosSent[slot] = macro }, using: { mouse in
            try mouse.apply(macro: macroReports, format: format)
            return try mouse.apply(report, as: .buttons, profile: profile, readingBack: readsBack)
        })
    }

    // MARK: Profiles

    /// Switches the mouse to another on-board profile and shows that profile's settings
    func selectProfile(_ number: Int) {
        guard var profiles = settings?.profiles, profiles.current != number else { return }
        sent = [:]
        profiles.current = number
        change(to: profiles) { [weak self] in self?.refresh() }
    }

    func setProfileCount(_ count: Int) {
        guard var profiles = settings?.profiles, profiles.count != count else { return }
        profiles.count = count
        let mustSwitch = profiles.current > count
        if mustSwitch { profiles.current = count }
        change(to: profiles) { [weak self] in if mustSwitch { self?.refresh() } }
    }

    private func change(to profiles: ProfileSettings, then done: @escaping @MainActor () -> Void) {
        send(profiles.writeReport, as: .profiles, then: done) { try $0.apply(profiles) }
    }

    private func show(_ raw: RawReports) {
        guard let model = knownModel else { return }
        var (completed, assumed) = FactoryDefaults.completing(raw, for: model, isWired: isWired)
        for key in assumed { completed[key] = sent[key] ?? completed[key] }
        sent = sent.filter { assumed.contains($0.key) }
        unconfirmed.formIntersection(assumed)
        DebugLog.shared.note(
            "app: read as \(model.displayName): returned \(raw.keys.map(\.rawValue).sorted()), defaults for \(assumed.map(\.rawValue).sorted())"
        )
        // Some Bluetooth details arrive after the mouse is found
        if transport == .bluetooth { deviceDetails = mouse?.details }
        self.assumed = assumed
        self.raw = completed
        settings = MouseSettings(raw: completed, model: model)
        revertDPI()
        lastRead = Date()
        phase = .ready
    }

    private func handle(_ event: MouseEvent, modelID: UInt8, from connection: MouseConnection) {
        guard connection === mouse else { return }
        identify(modelID)
        // A mouse that went to sleep says it is awake again by sending events
        if wentQuiet, phase != .reading {
            wentQuiet = false
            refresh()
        }
        switch event {
        case .battery(let reported):
            let new = reported.connected(byCable: isWired)
            if new != battery { battery = new }
            isBatteryFromService = false
        case .dpiStage(let stage):
            // The DPI button was pressed. The editor follows it, over a stage picked there
            // and not applied yet: the press is the later choice, and is already in effect
            settings?.dpi?.activeStage = stage
            if let count = dpiDraft?.stageCount, stage < count { dpiDraft?.activeStage = stage }
        case .polling(let value):
            settings?.polling = knownModel?.polling(fromEvent: value)
            confirmPollingRate()
        case .lightMode(let value):
            if let mode = knownModel?.lightMode(fromEvent: value) { settings?.lighting?.mode = mode }
        case .profile(let index):
            if settings?.profiles?.current != index + 1, !isWriting {
                sent = [:]
                refresh()
            }
        case .commandResult, .unknown:
            break
        }
    }

    /// Models differ in what a rate-change event carries, so the report itself is read where the
    /// mouse returns it
    private func confirmPollingRate() {
        guard let mouse, !assumed.contains(.polling), !isWriting else { return }
        let profile = activeProfile
        Task {
            let report = await Task.detached { mouse.readReport(.polling, profile: profile) }.value
            guard let report, mouse === self.mouse, !isWriting, phase == .ready else { return }
            show(report, for: .polling)
        }
    }

    // MARK: Debug log

    /// Starts or stops recording everything exchanged with the mouse. Starting also reads the
    /// mouse again, so the log holds a whole read
    func setLogging(_ isOn: Bool) {
        DebugLog.shared.isEnabled = isOn
        isLogging = isOn
        guard isOn else { return }
        hasLog = true
        DebugLog.shared.note(logHeader)
        if canRefresh { refresh(askingAgain: true) }
    }

    private var logHeader: String {
        var lines = ["\(About.appName) \(ReleaseVersion.current), macOS \(ProcessInfo.processInfo.operatingSystemVersionString)"]
        if let simulation { lines.append("Simulated mouse: \(simulation.title)") }
        lines.append("Model: \(modelName)" + ((knownModel?.id ?? unknownModelID).map { String(format: ", id 0x%02x", $0) } ?? ""))
        if let note = knownModel?.variantNote {
            lines.append("Variant: \(note), \(chosenModel == nil ? "recognized from its reports" : "chosen by the user")")
        }
        lines.append("Connection: \(mouse == nil ? "none" : transport.name), state: \(phase)")
        lines.append("Firmware: \(firmware?.text ?? "unknown")")
        if let battery { lines.append(String(format: "Battery: %d%%, status 0x%02x", battery.percent, battery.status)) }
        if !assumed.isEmpty { lines.append("Not returned by the mouse: \(assumed.map(\.rawValue).sorted().joined(separator: ", "))") }
        for spec in ReadSpec.all {
            if let report = raw?[spec.key], !assumed.contains(spec.key) { lines.append("\(spec.key.rawValue): \(hexString(report))") }
        }
        let shown = [mouse?.details ?? deviceDetails].compactMap { $0 }
        let interfaces = simulation != nil ? shown : DeviceDetails.interfaces() + shown.filter { $0.bluetooth != nil }
        lines.append("Interfaces from this vendor: \(interfaces.count)")
        for details in interfaces {
            lines.append("")
            lines += details.rows.map { "  \($0.label): \($0.value)" }
            if let descriptor = details.reportDescriptor { lines.append("  Report Descriptor: \(hexString(descriptor))") }
        }
        lines.append("")
        lines.append("Lines below: SET = sent to the device, GET = read from it, EVT = announced by it")
        return lines.joined(separator: "\n")
    }

    func saveLog() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "Shark Config Debug Log \(Date().formatted(.iso8601.year().month().day())).txt"
        panel.message = "Holds the device details and every report exchanged with the mouse since logging was switched on."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Data(DebugLog.shared.text.utf8).write(to: url)
        } catch {
            writeError = error.localizedDescription
        }
    }

    // MARK: Backup

    /// Game Mode belongs to the computer, but a backup carries it too
    weak var acceleration: PointerAcceleration?

    /// Saves every profile, the stored macros and Game Mode to a file
    func saveBackup() {
        guard let raw, let model = knownModel else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "Mouse Backup \(Date().formatted(.iso8601.year().month().day())).json"
        panel.message = "Saves all profiles, the stored macros and Game Mode so they can be restored later."
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let name = isDemo ? "demo data" : deviceName
        let firmware = firmware?.text ?? ""
        let gameMode = acceleration?.isOff
        let profileInUse = activeProfile
        let mouse = mouse
        isWriting = true
        Task {
            let result = await Task.detached {
                Result {
                    let contents = try mouse?.readForBackup(for: model) ?? (profiles: [profileInUse: raw], macros: [:])
                    let profileSettings = contents.profiles[1]?[.profiles].flatMap(ProfileSettings.init(report:))
                    let backup = Backup(
                        model: model,
                        deviceName: name,
                        firmware: firmware,
                        savedAt: Date(),
                        profileSettings: profileSettings,
                        profiles: contents.profiles,
                        macros: contents.macros,
                        gameMode: gameMode
                    )
                    try backup.data().write(to: url, options: .atomic)
                }
            }.value
            isWriting = false
            if case .failure(let error) = result { NSAlert(error: error).runModal() }
        }
    }

    /// Checks a backup file in full, then writes it into the mouse
    func restoreBackup() {
        guard canRewrite, let mouse, let model = knownModel else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.message = "Choose a backup saved from this mouse model."
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let profileInUse = activeProfile
        isWriting = true
        Task {
            let checked = await Task.detached {
                Result {
                    let backup = try Backup(data: Data(contentsOf: url))
                    let current = mouse.readEverything(for: model).profiles
                    return (backup, try backup.restorePlan(on: model, current: current, profileInUse: profileInUse))
                }
            }.value
            guard case .success(let (backup, plan)) = checked else {
                isWriting = false
                if case .failure(let error) = checked { writeError = error.localizedDescription }
                return
            }
            guard confirmRestoring(backup, plan: plan) else {
                isWriting = false
                return
            }
            sent = [:]
            let result = await Task.detached { Result { try mouse.restore(plan, for: model) } }.value
            isWriting = false
            if case .failure(let error) = result { writeError = error.localizedDescription }
            if let gameMode = plan.gameMode { acceleration?.setOff(gameMode) }
            refresh()
        }
    }

    private func confirmRestoring(_ backup: Backup, plan: Backup.RestorePlan) -> Bool {
        let confirmation = NSAlert()
        confirmation.messageText = "Restore the settings from this backup?"
        switch backup.scope {
        case .oneProfile:
            confirmation.informativeText = "This backup holds one profile. "
                + "The settings of profile \(activeProfile) will be replaced."
        case .wholeMouse:
            var parts = ["All profiles will be replaced"]
            if !plan.macros.isEmpty { parts.append("the macros in the backup will be stored again") }
            if let gameMode = plan.gameMode { parts.append("Game Mode will be turned \(gameMode ? "on" : "off")") }
            confirmation.informativeText = parts.joined(separator: ", ") + "."
        }
        confirmation.addButton(withTitle: "Restore")
        confirmation.addButton(withTitle: "Cancel")
        return confirmation.runModal() == .alertFirstButtonReturn
    }

    /// Does what replugging the mouse does. Clears a firmware fault where clicks arrive late
    func reconnect() {
        guard canReconnect, let mouse else { return }
        do {
            try mouse.reconnect()
        } catch {
            writeError = error.localizedDescription
        }
    }

    /// The firmware has no reset command; this writes the values a new mouse holds
    func resetProfile() {
        guard canRewrite,
              let mouse,
              let model = knownModel,
              let raw,
              let reports = FactoryDefaults.reports(for: model, current: raw, isWired: isWired)
        else { return }
        let confirmation = NSAlert()
        confirmation.alertStyle = .warning
        confirmation.messageText = "Reset profile \(activeProfile) to factory defaults?"
        confirmation.informativeText = "Its DPI stages, buttons, polling rate, sensor options and power timers go back to "
            + "how the mouse was shipped. Lighting, stored macros and the other profiles are not changed."
        confirmation.addButton(withTitle: "Reset")
        confirmation.addButton(withTitle: "Cancel")
        guard confirmation.runModal() == .alertFirstButtonReturn else { return }
        sent = [:]
        write(reports, to: mouse)
    }

    func resetEverything() {
        guard canRewrite, let mouse, let model = knownModel else { return }
        let confirmation = NSAlert()
        confirmation.alertStyle = .critical
        confirmation.messageText = "Reset the entire mouse to factory defaults?"
        confirmation.informativeText = "All five profiles go back to their defaults, lighting included, and the mouse is "
            + "left with a single profile. Stored macros stay in the mouse but no button uses them. Save a backup first "
            + "if you may want the current settings again."
        confirmation.addButton(withTitle: "Reset Everything")
        confirmation.addButton(withTitle: "Cancel")
        guard confirmation.runModal() == .alertFirstButtonReturn else { return }
        sent = [:]
        isWriting = true
        Task {
            let result = await Task.detached { Result { try mouse.resetEverything(for: model) } }.value
            isWriting = false
            if case .failure(let error) = result { writeError = error.localizedDescription }
            refresh()
        }
    }

    private func write(_ reports: [(key: ReportKey, report: [UInt8])], to mouse: MouseConnection) {
        let profile = activeProfile
        let unreadable = Set(reports.map(\.key).filter { !readsBack($0) })
        let model = knownModel
        isWriting = true
        Task {
            let result = await Task.detached {
                Result {
                    for (key, report) in reports {
                        do {
                            _ = try mouse.apply(
                                report,
                                as: key,
                                profile: profile,
                                readingBack: !unreadable.contains(key),
                                isSame: model?.holdSameSettings(as: key)
                            )
                        } catch MouseError.notConfirmed where unreadable.contains(key) {
                            // Sent, with nothing to tell whether the mouse took it
                        }
                    }
                }
            }.value
            isWriting = false
            if case .failure(let error) = result { writeError = error.localizedDescription }
            for (key, report) in reports where unreadable.contains(key) { sent[key] = report }
            refresh()
        }
    }
}
