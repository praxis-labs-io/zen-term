import AppLog
import CoreGraphics
import Foundation
import ZenTermCore

// zenterm-core reads a `float =` line; the Mac makes its `dir:` a URL and logs its problems.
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

    /// The float a line makes, or nil for one the core drops.
    nonisolated static func usableID(_ value: String) -> String? {
        let line = configFloatLine(value: value, fallbackOrder: 0, home: NSHomeDirectory())
        guard case .read(let float, _) = line, KeyChord.parse(float.key) != nil else { return nil }
        return float.id
    }

    nonisolated static func fields(_ value: String) -> [String: String] { configFloatFields(value: value) }

    nonisolated static func settingField(_ field: String, to value: String, in segment: String) -> String? {
        configFloatSettingField(segment: segment, field: field, value: value)
    }

    nonisolated static func resolveDir(_ text: String) -> URL? {
        configFloatDir(text: text, home: NSHomeDirectory()).map(directoryURL)
    }

    // A relative `dir:` joins this process's folder, so the URL standardizes again.
    fileprivate nonisolated static func directoryURL(_ path: String) -> URL {
        URL(fileURLWithPath: path).standardizedFileURL
    }

    fileprivate nonisolated static func persistence(_ persistence: FloatPersistence) -> ToolFloat.Persistence {
        switch persistence {
        case .ephemeral: .ephemeral
        case .directory: .directory
        case .window: .window
        }
    }

    static func log(_ drop: FloatDrop) {
        switch drop {
        case .missingTitle:
            Log.warning(
                "GeneralConfig: float line needs a `title:` with at least one letter or number — ignored",
                category: .toolFloat)
        case .missingCommand(let id, _):
            Log.warning(
                "GeneralConfig: float `\(id)` missing required `command:` — ignored", category: .toolFloat)
        case .missingKey(let id, _):
            Log.warning(
                "GeneralConfig: float `\(id)` missing required `key:` — ignored", category: .toolFloat)
        case .unusableKey(let id, _, let keySpec):
            Log.warning(
                "GeneralConfig: float `\(id)` has an unparseable `key:\(keySpec)` — ignored",
                category: .toolFloat)
        }
    }

    static func log(_ problem: FloatFieldProblem, of id: String) {
        switch problem {
        case .orderNotInteger(let raw):
            Log.warning(
                "GeneralConfig: float `\(id)` has a non-integer `order:\(raw)` — using file order",
                category: .toolFloat)
        case .fractionUnreadable(let which, let raw):
            let field = configField(which)
            Log.warning(
                "GeneralConfig: float `\(id)` has an unparseable `\(field)\(raw)` — using "
                    + "\(fractionText(defaultFraction))", category: .toolFloat)
        case .fractionClamped(let which, let raw, let to):
            Log.warning(
                "GeneralConfig: float `\(id)` `\(configField(which))\(raw)` out of range "
                    + "\(fractionText(fractionRange.lowerBound))…\(fractionText(fractionRange.upperBound)) — "
                    + "clamped to \(fractionText(CGFloat(to)))", category: .toolFloat)
        case .persistUnknown(let raw):
            Log.warning(
                "GeneralConfig: float `\(id)` has unknown `persist:\(raw)` — using `none`", category: .toolFloat)
        case .toolbarUnknown(let raw):
            Log.warning(
                "GeneralConfig: float `\(id)` has unknown `toolbar:\(raw)` — showing the button",
                category: .toolFloat)
        }
    }

    private static func configField(_ field: FractionField) -> String {
        switch field {
        case .width: "width:"
        case .height: "height:"
        }
    }
}

extension ToolFloat {
    init(_ keyed: KeyedFloat) {
        let float = keyed.float
        self.init(
            id: float.id,
            order: Int(float.order),
            title: float.title,
            icon: float.icon,
            command: float.command,
            dir: float.dir.map(ToolFloatConfig.directoryURL),
            widthFraction: CGFloat(float.widthFraction),
            heightFraction: CGFloat(float.heightFraction),
            requiresGitRepo: float.requiresGitRepo,
            persist: ToolFloatConfig.persistence(float.persist),
            toggle: keyed.chord,
            showsInToolbar: float.showsInToolbar)
    }
}
