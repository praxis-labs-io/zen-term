import Foundation

/// A terminal's OSC 7501 status as zen-server keeps it, with or without a viewer.
public struct ServerProgramStatus: Equatable, Sendable {
    /// The program's root report, its words untranslated.
    public struct Report: Equatable, Sendable {
        /// `idle`, `working`, `done`, `blocked` or `error`.
        public let state: String
        /// `permission`, `question` or `auth`, on a `blocked` report that names one.
        public let kind: String?
        public let app: String
        public let title: String
        public let message: String

        public init(state: String, kind: String? = nil, app: String = "", title: String = "", message: String = "") {
            self.state = state
            self.kind = kind
            self.app = app
            self.title = title
            self.message = message
        }

        init?(json: Any?) {
            guard let fields = json as? [String: Any], let state = fields["state"] as? String else { return nil }
            self.init(
                state: state, kind: fields["kind"] as? String, app: fields["app"] as? String ?? "",
                title: fields["title"] as? String ?? "", message: fields["msg"] as? String ?? "")
        }
    }

    /// Nil once the program cleared it or ended.
    public let report: Report?
    /// How many times the report has left `working`: each is a finished turn.
    public let turn: UInt64

    public init(report: Report?, turn: UInt64) {
        self.report = report
        self.turn = turn
    }
}

extension ServerProgramStatus.Report: Decodable {
    private enum CodingKeys: String, CodingKey {
        case state, kind, app, title
        case message = "msg"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            state: try c.decode(String.self, forKey: .state), kind: try c.decodeIfPresent(String.self, forKey: .kind),
            app: try c.decodeIfPresent(String.self, forKey: .app) ?? "",
            title: try c.decodeIfPresent(String.self, forKey: .title) ?? "",
            message: try c.decodeIfPresent(String.self, forKey: .message) ?? "")
    }
}
