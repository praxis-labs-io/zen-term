import Foundation

internal import ZenTermCore

public struct ControlRequest: Encodable, Equatable, Sendable {
    public let v: Int
    public let id: Int
    public let cmd: ControlCommand
    public let args: ControlArgs
    public let caller: ControlCaller?

    public init(
        id: Int, cmd: ControlCommand, args: ControlArgs = ControlArgs(), caller: ControlCaller? = nil,
        v: Int = ControlWire.version
    ) {
        self.v = v
        self.id = id
        self.cmd = cmd
        self.args = args
        self.caller = caller
    }

    /// Why a line is not a request, with the `id` it carried when one could be read.
    public struct Rejection: Error, Equatable, Sendable {
        public let id: Int?
        public let error: ControlError
    }

    /// Decodes one line, with or without its newline.
    public static func decode(_ line: Data) -> Result<ControlRequest, Rejection> {
        switch controlRequestDecode(line: line) {
        case .decoded(let canonicalJson):
            guard let parsed = try? JSONDecoder().decode(DecodedRequest.self, from: canonicalJson) else {
                return .failure(
                    Rejection(id: nil, error: ControlError(.badRequest, "The request is not a JSON object.")))
            }
            return .success(
                ControlRequest(
                    id: parsed.id, cmd: parsed.cmd, args: parsed.args, caller: parsed.caller, v: parsed.v))
        case .rejected(let id, let errorCode, let message):
            let code = ControlErrorCode(rawValue: errorCode) ?? .badRequest
            return .failure(Rejection(id: id.map(Int.init), error: ControlError(code, message)))
        }
    }

    private struct DecodedRequest: Decodable {
        let v: Int
        let id: Int
        let cmd: ControlCommand
        let args: ControlArgs
        let caller: ControlCaller?
    }
}
