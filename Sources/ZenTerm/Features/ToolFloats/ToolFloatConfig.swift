import AppLog
import CoreGraphics
import Foundation
import ZenTermCore

// zenterm-core reads a `float =` line; the Mac judges its `key:`, makes its `dir:` a URL and words its problems.
enum ToolFloatConfig {
    private nonisolated static let defaults = configFloatDefaults()
    /// Defaults are shared with `ConfigWriter`, which omits a field equal to its default.
    nonisolated static let defaultIcon = defaults.icon
    nonisolated static let defaultFraction = CGFloat(defaults.fraction)
    nonisolated static let defaultPersist = persistence(defaults.persist)

    static let fractionRange: ClosedRange<CGFloat> = CGFloat(defaults.fractionMin)...CGFloat(defaults.fractionMax)
    static func clampedFraction(_ value: Double) -> CGFloat {
        CGFloat(configFloatClampedFraction(value: value))
    }
    nonisolated static func fractionText(_ value: CGFloat) -> String { String(format: "%g", Double(value)) }

    nonisolated static func slug(forTitle title: String) -> String { configFloatSlug(title: title) }

    /// `ConfigWriter` matches lines through this, so it can never disagree with the parser on which float a line is.
    nonisolated static func identity(_ value: String) -> String? { configFloatId(value: value) }

    /// The float a line makes, or nil for one `parseLine` drops.
    nonisolated static func usableID(_ value: String) -> String? {
        let line = configFloatLine(value: value, fallbackOrder: 0, home: NSHomeDirectory())
        guard case .read(let float, _) = line, KeyChord.parse(float.key) != nil else { return nil }
        return float.id
    }

    nonisolated static func fields(_ value: String) -> [String: String] { configFloatFields(value: value) }

    nonisolated static func settingField(_ field: String, to value: String, in segment: String) -> String? {
        configFloatSettingField(segment: segment, field: field, value: value)
    }

    static func inDisplayOrder(_ floats: [ToolFloat]) -> [ToolFloat] {
        configFloatDisplayOrder(places: floats.map { FloatPlace(id: $0.id, order: Int64($0.order)) })
            .map { floats[Int($0)] }
    }

    static func parse(_ value: String, fallbackOrder: Int = 0) -> ToolFloat? {
        parseLine(value, fallbackOrder: fallbackOrder).float
    }

    static func parseLine(
        _ value: String, fallbackOrder: Int = 0
    ) -> (float: ToolFloat?, diagnostics: [ConfigDiagnostic]) {
        switch configFloatLine(value: value, fallbackOrder: Int64(fallbackOrder), home: NSHomeDirectory()) {
        case .dropped(let drop): return (nil, [report(drop)])
        case .read(let float, let problems): return judged(float, problems)
        }
    }

    private static func judged(
        _ float: ConfigFloat, _ problems: [FloatFieldProblem]
    ) -> (float: ToolFloat?, diagnostics: [ConfigDiagnostic]) {
        guard let toggle = KeyChord.parse(float.key) else {
            return (nil, [report(.unusableKey(id: float.id, title: float.title, key: float.key))])
        }
        let toolFloat = ToolFloat(
            id: float.id,
            order: Int(float.order),
            title: float.title,
            icon: float.icon,
            command: float.command,
            dir: float.dir.map(directoryURL),
            widthFraction: CGFloat(float.widthFraction),
            heightFraction: CGFloat(float.heightFraction),
            requiresGitRepo: float.requiresGitRepo,
            persist: persistence(float.persist),
            toggle: toggle,
            showsInToolbar: float.showsInToolbar)
        return (toolFloat, problems.map { report($0, of: float) })
    }

    nonisolated static func resolveDir(_ text: String) -> URL? {
        configFloatDir(text: text, home: NSHomeDirectory()).map(directoryURL)
    }

    // A relative `dir:` joins this process's folder, so the URL standardizes again.
    private nonisolated static func directoryURL(_ path: String) -> URL {
        URL(fileURLWithPath: path).standardizedFileURL
    }

    private nonisolated static func persistence(_ persistence: FloatPersistence) -> ToolFloat.Persistence {
        switch persistence {
        case .ephemeral: .ephemeral
        case .directory: .directory
        case .window: .window
        }
    }

    private static func report(_ drop: FloatDrop) -> ConfigDiagnostic {
        switch drop {
        case .missingTitle:
            Log.warning(
                "GeneralConfig: float line needs a `title:` with at least one letter or number — ignored",
                category: .toolFloat)
            return dropped("a float line", .floatMissingField("title:"))
        case .missingCommand(let id, let title):
            Log.warning(
                "GeneralConfig: float `\(id)` missing required `command:` — ignored", category: .toolFloat)
            return dropped(title, .floatMissingField("command:"))
        case .missingKey(let id, let title):
            Log.warning(
                "GeneralConfig: float `\(id)` missing required `key:` — ignored", category: .toolFloat)
            return dropped(title, .floatMissingField("key:"))
        case .unusableKey(let id, let title, let keySpec):
            Log.warning(
                "GeneralConfig: float `\(id)` has an unparseable `key:\(keySpec)` — ignored",
                category: .toolFloat)
            return dropped(title, .floatUnusableKey(keySpec))
        }
    }

    private static func report(_ problem: FloatFieldProblem, of float: ConfigFloat) -> ConfigDiagnostic {
        let (id, label) = (float.id, float.title)
        switch problem {
        case .orderNotInteger(let raw):
            Log.warning(
                "GeneralConfig: float `\(id)` has a non-integer `order:\(raw)` — using file order",
                category: .toolFloat)
            return fieldInvalid(id, label, "order:", got: raw, using: "file order")
        case .fractionUnreadable(let which, let raw):
            let field = configField(which)
            Log.warning(
                "GeneralConfig: float `\(id)` has an unparseable `\(field)\(raw)` — using "
                    + "\(fractionText(defaultFraction))", category: .toolFloat)
            return fieldInvalid(id, label, field, got: raw, using: fractionText(defaultFraction))
        case .fractionClamped(let which, let raw, let to):
            let (field, clamped) = (configField(which), CGFloat(to))
            Log.warning(
                "GeneralConfig: float `\(id)` `\(field)\(raw)` out of range "
                    + "\(fractionText(fractionRange.lowerBound))…\(fractionText(fractionRange.upperBound)) — "
                    + "clamped to \(fractionText(clamped))", category: .toolFloat)
            return fieldClamped(id, label, field, got: raw, to: fractionText(clamped))
        case .persistUnknown(let raw):
            Log.warning(
                "GeneralConfig: float `\(id)` has unknown `persist:\(raw)` — using `none`", category: .toolFloat)
            return fieldInvalid(id, label, "persist:", got: raw, using: "none")
        case .toolbarUnknown(let raw):
            Log.warning(
                "GeneralConfig: float `\(id)` has unknown `toolbar:\(raw)` — showing the button",
                category: .toolFloat)
            return fieldInvalid(id, label, "toolbar:", got: raw, using: "true")
        }
    }

    private static func configField(_ field: FractionField) -> String {
        switch field {
        case .width: "width:"
        case .height: "height:"
        }
    }

    private static func dropped(_ label: String, _ problem: ConfigDiagnostic.Problem) -> ConfigDiagnostic {
        ConfigDiagnostic(scope: .toolFloat(label: label), problem: problem)
    }

    private static func fieldInvalid(
        _ id: String, _ label: String, _ field: String, got: String, using: String
    ) -> ConfigDiagnostic {
        ConfigDiagnostic(
            scope: .toolFloatField(id: id, label: label),
            problem: .floatFieldInvalid(field: field, got: got, using: using))
    }
    private static func fieldClamped(
        _ id: String, _ label: String, _ field: String, got: String, to: String
    ) -> ConfigDiagnostic {
        ConfigDiagnostic(
            scope: .toolFloatField(id: id, label: label),
            problem: .floatFieldClamped(field: field, got: got, to: to))
    }
}
