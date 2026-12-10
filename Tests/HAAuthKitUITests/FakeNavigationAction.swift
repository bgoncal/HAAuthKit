#if canImport(WebKit)
import WebKit

/// A navigation the web view never made, to hand to the view model's delegate methods.
final class FakeNavigationAction: WKNavigationAction {
    private let fakeRequest: URLRequest
    private let fakeTargetFrame: WKFrameInfo?

    init(url: URL, targetFrame: WKFrameInfo? = nil) {
        self.fakeRequest = URLRequest(url: url)
        self.fakeTargetFrame = targetFrame
        super.init()
        // WebKit objects made outside WebKit must never be released: their deallocation reaches
        // for state only WebKit sets up.
        _ = Unmanaged.passRetained(self)
    }

    override var request: URLRequest {
        fakeRequest
    }

    override var targetFrame: WKFrameInfo? {
        fakeTargetFrame
    }
}
#endif
