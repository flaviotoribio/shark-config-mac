import SharkKit

enum Command: Equatable {
    case help
    case version
    case read
    case raw
    case battery
    case list
    case reconnect
    case polling(hertz: Int, forReceiver: Bool)
    case dpi(stage: Int, dpi: Int)
    case dpiRewrite
    case power(sleepSteps: Int, deepSleepMinutes: Int, debounceSteps: Int)
    case sensor(angleSnap: Bool, rippleControl: Bool)
    case button(slot: Int, function: String)
    case buttonRewrite
    case profile(Int)
    case backup(path: String)
    case restore(path: String)
    case reset
    case resetAll
    case macro(slot: Int)
    case macroSet(slot: Int, macro: Macro)
}

/// The command line: optional settings and one command
struct Invocation: Equatable {
    /// The on-board profile to read and change; without the option, the one in use
    let profile: Int?
    /// Which model the mouse is, for one that cannot say so itself
    let model: String?
    /// Which of several connected mice: its number or ID in `list`; without the option, the first
    let mouse: String?
    let command: Command

    init(arguments: [String]) throws {
        var words = arguments
        profile = try Self.take("--profile", from: &words).map(integer)
        model = try Self.take("--model", from: &words)?.lowercased()
        mouse = try Self.take("--mouse", from: &words)?.lowercased()
        command = try Command(name: words.first ?? "read", parameters: Array(words.dropFirst()))
    }

    private static func take(_ name: String, from words: inout [String]) throws -> String? {
        guard let option = words.firstIndex(of: name) else { return nil }
        guard words.indices.contains(option + 1) else { throw UsageError() }
        let value = words[option + 1]
        words.removeSubrange(option...(option + 1))
        return value
    }
}

extension Command {
    init(name: String, parameters: [String]) throws {
        switch (name, parameters.count) {
        case ("help", 0), ("-h", 0), ("--help", 0):
            self = .help
        case ("version", 0), ("--version", 0):
            self = .version
        case ("read", 0):
            self = .read
        case ("raw", 0):
            self = .raw
        case ("battery", 0):
            self = .battery
        case ("list", 0):
            self = .list
        case ("reconnect", 0):
            self = .reconnect
        case ("polling", 1):
            self = .polling(hertz: try integer(parameters[0]), forReceiver: false)
        case ("polling", 2) where parameters[0] == "receiver":
            self = .polling(hertz: try integer(parameters[1]), forReceiver: true)
        case ("dpi", 1) where parameters[0] == "rewrite":
            self = .dpiRewrite
        case ("dpi", 2):
            self = .dpi(stage: try integer(parameters[0]), dpi: try integer(parameters[1]))
        case ("power", 3):
            self = .power(
                sleepSteps: try integer(parameters[0]),
                deepSleepMinutes: try integer(parameters[1]),
                debounceSteps: try integer(parameters[2])
            )
        case ("sensor", 2):
            self = .sensor(angleSnap: try isOn(parameters[0]), rippleControl: try isOn(parameters[1]))
        case ("button", 1) where parameters[0] == "rewrite":
            self = .buttonRewrite
        case ("button", 2):
            self = .button(slot: try integer(parameters[0]), function: parameters[1])
        case ("profile", 1):
            self = .profile(try integer(parameters[0]))
        case ("backup", 1):
            self = .backup(path: parameters[0])
        case ("restore", 1):
            self = .restore(path: parameters[0])
        case ("reset", 0):
            self = .reset
        case ("reset", 1) where parameters[0] == "all":
            self = .resetAll
        case ("macro", 1):
            self = .macro(slot: try integer(parameters[0]))
        case ("macro-set", 3...):
            self = .macroSet(
                slot: try integer(parameters[0]),
                macro: Macro(
                    playback: try playback(parameters[1]),
                    steps: try parameters.dropFirst(2).flatMap(keyTap)
                )
            )
        default:
            throw UsageError()
        }
    }
}

private let defaultKeyDelay = 50

private func integer(_ word: String) throws -> Int {
    guard let number = Int(word) else { throw UsageError() }
    return number
}

private func isOn(_ word: String) throws -> Bool {
    switch word {
    case "on": true
    case "off": false
    default: throw UsageError()
    }
}

private func playback(_ word: String) throws -> Macro.Playback {
    switch word {
    case "hold": .whileHeld
    case "toggle": .untilAnyButton
    default: .times(try integer(word))
    }
}

/// `<key>[:<ms>]` as a press and a release of that key
private func keyTap(_ word: String) throws -> [Macro.Step] {
    let parts = word.split(separator: ":", omittingEmptySubsequences: false)
    guard let name = parts.first, parts.count <= 2 else { throw UsageError() }
    let delay = try parts.count == 2 ? integer(String(parts[1])) : defaultKeyDelay
    guard let key = KeyboardKey.all.first(where: { $0.name.lowercased() == name.lowercased() }) else {
        throw ToolError.invalid("key \(name)")
    }
    return [
        Macro.Step(input: .key(key), isPress: true, delay: delay),
        Macro.Step(input: .key(key), isPress: false, delay: delay),
    ]
}

extension Command {
    /// What Bluetooth does not carry: the polling rate, profiles, macros, and whatever rewrites
    /// or reads every profile
    var needsCableOrDongle: Bool {
        switch self {
        case .polling, .profile, .restore, .reset, .resetAll, .macro, .macroSet, .reconnect: true
        default: false
        }
    }
}
