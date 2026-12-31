import AppKit

enum ChromeType {
    enum Role: CaseIterable {
        case display, title, body, small, caption

        var pointSize: CGFloat {
            switch self {
            case .display: 22
            case .title: 15
            case .body: 13
            case .small: 12
            case .caption: 11
            }
        }

        var weight: Weight {
            switch self {
            case .display, .title: .semibold
            case .body, .small, .caption: .regular
            }
        }
    }

    enum Weight {
        case regular, medium, semibold

        var nsWeight: NSFont.Weight {
            switch self {
            case .regular: .regular
            case .medium: .medium
            case .semibold: .semibold
            }
        }
    }

    enum Reading {
        static let heading: CGFloat = 30
        static let subheading: CGFloat = 17
        static let table: CGFloat = 14
        static let tracking: CGFloat = -0.02
    }

    enum Showcase {
        static var heading: NSFont { inter(30, weight: .semibold) }
        static var step: NSFont { inter(28, weight: .semibold) }
        static var supporting: NSFont { inter(Role.title.pointSize, weight: .regular) }

        static func welcomeTitle(_ width: CGFloat) -> NSFont {
            inter(min(54, max(30, width * 0.0425)), weight: .semibold)
        }

        static func welcomeDetail(_ width: CGFloat) -> NSFont {
            inter(min(18, max(14, width * 0.0155)), weight: .regular)
        }

        private static func inter(_ size: CGFloat, weight: Weight) -> NSFont {
            let resources = ShowcaseResources.current
            let face = weight == .regular ? resources?.regular : resources?.semibold
            guard let face else { return .systemFont(ofSize: size, weight: weight.nsWeight) }
            return CTFontCreateWithGraphicsFont(face, size, nil, nil) as NSFont
        }

        static let titleTracking: CGFloat = -0.045
        static func action(_ size: ChromeMetrics.ShowcaseAction) -> NSFont {
            switch size {
            case .welcome: inter(Role.title.pointSize, weight: .semibold)
            case .footer: inter(14, weight: .semibold)
            case .sidebar: inter(Role.body.pointSize, weight: .semibold)
            }
        }
        static let actionTracking: CGFloat = -0.015
    }

    enum Face {
        case text, mono, digits
    }

    static let sectionLabel = font(.caption, weight: .medium)

    static func font(_ role: Role, weight: Weight? = nil, face: Face = .text) -> NSFont {
        let size = role.pointSize
        let weight = (weight ?? role.weight).nsWeight
        switch face {
        case .text: return .systemFont(ofSize: size, weight: weight)
        case .mono: return .monospacedSystemFont(ofSize: size, weight: weight)
        case .digits: return .monospacedDigitSystemFont(ofSize: size, weight: weight)
        }
    }
}
