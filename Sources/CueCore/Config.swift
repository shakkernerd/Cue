import Foundation

/// When a rule fires: the pointer pushed onto `edge` while exactly `modifiers` are held.
public struct Trigger: Hashable, Sendable {
    public var edge: Edge
    public var modifiers: Modifiers

    public init(edge: Edge, modifiers: Modifiers) {
        self.edge = edge
        self.modifiers = modifiers
    }
}

/// What a rule does when it fires.
public enum Action: Hashable, Sendable {
    /// Post this keystroke system-wide.
    case keys(KeySpec)
    /// Run this command through the user's login shell.
    case shell(String)

    // The shell receives literal bytes. Canonically equivalent Unicode can describe different commands.
    public static func == (lhs: Action, rhs: Action) -> Bool {
        switch (lhs, rhs) {
        case let (.keys(a), .keys(b)): a == b
        case let (.shell(a), .shell(b)): a.utf8.elementsEqual(b.utf8)
        default: false
        }
    }
}

public struct Rule: Hashable, Sendable {
    public var trigger: Trigger
    public var action: Action
    public var name: String?
    public var enabled: Bool

    public init(trigger: Trigger, action: Action, name: String? = nil, enabled: Bool = true) {
        self.trigger = trigger
        self.action = action
        self.name = name
        self.enabled = enabled
    }

    // Coordinated saves and draft replay must notice even canonically equivalent edits.
    package static func sameName(_ lhs: String?, _ rhs: String?) -> Bool {
        switch (lhs, rhs) {
        case let (a?, b?): a.utf8.elementsEqual(b.utf8)
        case (nil, nil): true
        default: false
        }
    }

    public static func == (lhs: Rule, rhs: Rule) -> Bool {
        lhs.trigger == rhs.trigger && lhs.action == rhs.action && lhs.enabled == rhs.enabled
            && sameName(lhs.name, rhs.name)
    }
}

/// The contents of `~/.config/cue/config.json`.
public struct Config: Equatable, Sendable {
    public var rules: [Rule]

    public init(rules: [Rule]) {
        self.rules = rules
    }

    /// The complete candidate in the same JSON schema accepted by the reader.
    public func encoded() throws -> Data {
        let objects: [[String: Any]] = rules.map { rule in
            let names = Modifiers.table.compactMap { entry in
                rule.trigger.modifiers.contains(entry.modifier) ? entry.names[0] : nil
            }
            let action: [String: String] = switch rule.action {
            case .keys(let keys): ["keys": keys.description]
            case .shell(let command): ["shell": command]
            }
            var object: [String: Any] = [
                "trigger": ["edge": rule.trigger.edge.rawValue, "modifiers": names],
                "action": action
            ]
            object["name"] = rule.name
            if !rule.enabled { object["enabled"] = false }
            return object
        }
        var data = try JSONSerialization.data(withJSONObject: ["rules": objects],
                                               options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        data.append(0x0A)
        return data
    }

    /// Parses and validates the config JSON. Every problem names its location, such as `rules[0].trigger.edge`.
    public static func parse(_ data: Data) throws(ConfigError) -> Config {
        let json: Any
        do {
            json = try JSONSerialization.jsonObject(with: data)
        } catch {
            let detail = (error as NSError).userInfo[NSDebugDescriptionErrorKey] as? String
            throw ConfigError("invalid JSON: \(detail ?? error.localizedDescription)")
        }
        let root = try object(json, at: "config", keys: ["rules"], required: ["rules"])
        guard let rulesJSON = root["rules"] as? [Any] else {
            throw ConfigError("rules: expected an array of rules")
        }

        var rules: [Rule] = []
        var firstIndexByTrigger: [Trigger: Int] = [:]
        for (index, ruleJSON) in rulesJSON.enumerated() {
            let path = "rules[\(index)]"
            let rule = try parseRule(ruleJSON, at: path)
            if let first = firstIndexByTrigger[rule.trigger] {
                throw ConfigError("\(path).trigger: same edge and modifiers as rules[\(first)]")
            }
            firstIndexByTrigger[rule.trigger] = index
            rules.append(rule)
        }
        return Config(rules: rules)
    }

    private static func parseRule(_ json: Any, at path: String) throws(ConfigError) -> Rule {
        let rule = try object(json, at: path, keys: ["trigger", "action", "name", "enabled"],
                              required: ["trigger", "action"])
        if let name = rule["name"], !(name is String) {
            throw ConfigError("\(path).name: expected a string")
        }
        var enabled = true
        if let value = rule["enabled"] {
            // NSNumber also bridges 0 and 1 to Bool. Require a JSON Boolean.
            guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else {
                throw ConfigError("\(path).enabled: expected true or false")
            }
            enabled = number.boolValue
        }
        return Rule(
            trigger: try parseTrigger(rule["trigger"]!, at: "\(path).trigger"),
            action: try parseAction(rule["action"]!, at: "\(path).action"),
            name: rule["name"] as? String,
            enabled: enabled
        )
    }

    private static func parseTrigger(_ json: Any, at path: String) throws(ConfigError) -> Trigger {
        let trigger = try object(json, at: path, keys: ["edge", "modifiers"], required: ["edge", "modifiers"])
        let edgeNames = Edge.allCases.map(\.rawValue).joined(separator: ", ")
        guard let edgeName = trigger["edge"] as? String, let edge = Edge(rawValue: edgeName.lowercased()) else {
            throw ConfigError("\(path).edge: expected one of \(edgeNames)")
        }
        guard let names = trigger["modifiers"] as? [Any] else {
            throw ConfigError("\(path).modifiers: expected an array such as [\"control\"]")
        }
        var modifiers: Modifiers = []
        for (index, nameJSON) in names.enumerated() {
            let itemPath = "\(path).modifiers[\(index)]"
            guard let name = nameJSON as? String, let modifier = Modifiers.named(name) else {
                throw ConfigError("\(itemPath): expected one of \(Modifiers.acceptedNames)")
            }
            if modifiers.contains(modifier) {
                throw ConfigError("\(itemPath): \"\(name)\" repeats a modifier")
            }
            modifiers.insert(modifier)
        }
        return Trigger(edge: edge, modifiers: modifiers)
    }

    private static let actionKinds = ["keys", "shell"]

    private static func parseAction(_ json: Any, at path: String) throws(ConfigError) -> Action {
        guard let action = json as? [String: Any] else {
            throw ConfigError("\(path): expected an object such as {\"keys\": \"ctrl+shift+4\"}")
        }
        let supported = actionKinds.joined(separator: ", ")
        guard action.count == 1, let entry = action.first else {
            throw ConfigError("\(path): expected exactly one action kind (\(supported)), found \(action.count)")
        }
        let (kind, value) = (entry.key, entry.value)
        switch kind {
        case "keys":
            guard let text = value as? String else {
                throw ConfigError("\(path).keys: expected a string such as \"ctrl+shift+4\"")
            }
            do {
                return .keys(try KeySpec.parse(text))
            } catch {
                throw ConfigError("\(path).keys: \(error)")
            }
        case "shell":
            guard let command = value as? String else {
                throw ConfigError("\(path).shell: expected a string such as \"open -a Safari\"")
            }
            guard !command.allSatisfy(\.isWhitespace) else {
                throw ConfigError("\(path).shell: expected a command, found an empty or blank string")
            }
            return .shell(command)
        default:
            throw ConfigError("\(path): unknown action kind \"\(kind)\"; supported: \(supported)")
        }
    }

    /// `json` as an object holding only `keys` and at least `required`.
    private static func object(
        _ json: Any, at path: String, keys: Set<String>, required: [String]
    ) throws(ConfigError) -> [String: Any] {
        guard let object = json as? [String: Any] else {
            throw ConfigError("\(path): expected an object")
        }
        if let unknown = object.keys.sorted().first(where: { !keys.contains($0) }) {
            throw ConfigError("\(path): unknown key \"\(unknown)\"")
        }
        if let missing = required.first(where: { object[$0] == nil }) {
            throw ConfigError("\(path): missing \"\(missing)\"")
        }
        return object
    }
}

public struct ConfigError: Error, Equatable, CustomStringConvertible {
    public let description: String

    public init(_ description: String) {
        self.description = description
    }
}
