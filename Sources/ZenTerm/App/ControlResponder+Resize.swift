import ControlProtocol
import Foundation
import PaneKit
import TabKit

extension ControlResponder {
    func resizePane(_ request: ControlRequest) -> ControlReply {
        switch Self.paneSize(request.args, verb: "pane.resize") {
        case .failure(let error): return .failure(error)
        case .success(nil): return .failure(ControlError(.badRequest, "pane.resize takes a width or a height."))
        case .success(let (axis, size)?):
            return resizing(request).flatMap { window, id, token in
                sizePane(token, in: id, of: window, axis: axis, to: size).map { $0 as any ControlPayload }
            }
        }
    }

    // The one width or height `args` carries, with the axis it sizes along. Nil when it carries neither.
    static func paneSize(_ args: ControlArgs, verb: String) -> Result<(SplitAxis, PaneExtent)?, ControlError> {
        if args.width != nil, args.height != nil {
            return .failure(ControlError(.badRequest, "\(verb) takes a width or a height, not both."))
        }
        guard let size = args.width ?? args.height else { return .success(nil) }
        guard size.isValid else {
            return .failure(
                ControlError(
                    .badRequest,
                    "A width or height is a fraction of the canvas above 0 and at most 1, or points above 0 such as "
                        + "\"440pt\"."))
        }
        return .success((args.width != nil ? .vertical : .horizontal, size))
    }

    func sizePane(
        _ token: Int, in id: TabID, of window: WindowController, axis: SplitAxis, to size: PaneExtent
    ) -> Result<PaneBoundsResult, ControlError> {
        guard let tab = window.controller(id) else {
            return .failure(ControlError(.notFound, "There is no pane \(token)."))
        }
        window.layOutUnmounted(tab)
        switch tab.resize(token: token, axis: axis, to: size) {
        case .success(let frame):
            return .success(PaneBoundsResult(pane: token, bounds: PaneGeometry.bounds(of: frame)))
        case .failure(.drawer):
            return .failure(ControlError(.badRequest, "Pane \(token) is a drawer, which pane.resize does not size."))
        case .failure(.float):
            return .failure(ControlError(.badRequest, "Pane \(token) is a float, which pane.resize does not size."))
        case .failure(.focusMode):
            return .failure(ControlError(.refused, "Pane \(token)'s tab is in Focus Mode. Exit Focus Mode to resize."))
        case .failure(.noSplit):
            let (side, extent) = axis == .vertical ? ("beside", "width") : ("above or below", "height")
            return .failure(
                ControlError(.failed, "Pane \(token) has no pane \(side) it, so its \(extent) is the canvas's."))
        }
    }

    private func resizing(_ request: ControlRequest) -> Result<(WindowController, TabID, Int), ControlError> {
        if request.args.pane != nil, let place = pages.page(request.args.pane, for: request) {
            if case .name(let name)? = request.args.pane, let addressed = locate(paneShowing: name) {
                let message = PaneAmbiguity.message(
                    name, named: "\(place.pane.token)", addressed: "\(addressed.pane.token)")
                return .failure(ControlError(.ambiguous, message))
            }
            return .success((place.window, place.tab, place.pane.token))
        }
        return pane(request.args.pane, for: request).map { ($0.window, $0.tab, $0.pane.token) }
    }
}
