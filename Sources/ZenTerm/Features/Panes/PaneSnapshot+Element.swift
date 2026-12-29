import ControlProtocol
import CoreGraphics
import PageKit

extension PaneSnapshot {
    static func terminalHasNoElement(_ token: Int) -> ControlError {
        ControlError(.refused, "Pane \(token) is a terminal. --selector captures an element of a page.")
    }

    static func drawn(
        _ page: PageSurface, selector: String?, token: Int, beneathCover: Bool
    ) async throws -> (image: CGImage, scale: CGFloat)? {
        guard let selector else { return await page.drawnImage(beneathCover: beneathCover) }
        do {
            return try await page.drawnElement(selector, beneathCover: beneathCover)
        } catch let error as PageElementError {
            throw elementError(error, selector: selector, token: token)
        } catch let error as PageScriptError {
            throw elementError(error, token: token)
        }
    }

    static func elementError(_ error: PageElementError, selector: String, token: Int) -> ControlError {
        let selector = DisplayName.singleLine(selector)
        let match = "The first match for \"\(selector)\""
        switch error {
        case .invalidSelector:
            return ControlError(.badRequest, "\"\(selector)\" is not a valid CSS selector.")
        case .noMatch:
            return ControlError(
                .refused,
                "Nothing on page \(token) matches \"\(selector)\". zen does not look inside iframes or shadow roots.")
        case .noSize:
            return ControlError(
                .refused, "\(match) on page \(token) has no size, so there is nothing to capture.")
        case .tooLarge(let element, let viewport):
            return ControlError(.refused, tooLarge(match, element: element, viewport: viewport, token: token))
        case .unreachable:
            return ControlError(
                .refused, "\(match) is outside page \(token)'s viewport and can't be scrolled into it.")
        case .moved:
            return ControlError(.failed, "\(match) moved while page \(token) was captured.")
        }
    }

    static func elementError(_ error: PageScriptError, token: Int) -> ControlError {
        switch error {
        case .timedOut(let seconds):
            ControlError(.failed, "Page \(token) did not answer within \(Int(seconds)) seconds.")
        case .replaced:
            ControlError(.failed, "Page \(token) loaded another document while it was captured.")
        case .threw(let reason), .unencodable(let reason):
            ControlError(.failed, "Page \(token) could not be captured: \(DisplayName.singleLine(reason))")
        }
    }

    private static func tooLarge(_ match: String, element: CGSize, viewport: CGSize, token: Int) -> String {
        let width = Int(element.width.rounded(.up))
        let height = Int(element.height.rounded(.up))
        let shown = (width: Int(viewport.width), height: Int(viewport.height))
        let refusal =
            "\(match) is \(width) × \(height) CSS pixels, larger than page \(token)'s "
            + "\(shown.width) × \(shown.height) viewport."
        guard max(width, height) <= PageViewport.longestSide else { return refusal }
        let fits = PageViewport.size(width: max(width, shown.width), height: max(height, shown.height))
        return "\(refusal) Run `zen pane resize \(token) --viewport \(fits.text)` first."
    }
}
