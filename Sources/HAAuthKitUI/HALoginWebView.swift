#if canImport(WebKit)
import SwiftUI
import WebKit

#if canImport(UIKit)
private typealias PlatformViewRepresentable = UIViewRepresentable
#else
private typealias PlatformViewRepresentable = NSViewRepresentable
#endif

/// The login web view alone, for a screen that brings its own chrome around it. `HALoginView` is the
/// ready-made screen.
public struct HALoginWebView: View {
    private let webView: WKWebView

    public init(viewModel: HALoginViewModel) {
        self.webView = viewModel.webView
    }

    public var body: some View {
        Representable(webView: webView)
    }

    /// Hosts the view model's `WKWebView`; all WebKit behavior lives on the view model.
    private struct Representable: PlatformViewRepresentable {
        let webView: WKWebView

        #if canImport(UIKit)
        func makeUIView(context: Context) -> WKWebView {
            webView
        }

        func updateUIView(_ uiView: WKWebView, context: Context) {}
        #else
        func makeNSView(context: Context) -> WKWebView {
            webView
        }

        func updateNSView(_ nsView: WKWebView, context: Context) {}
        #endif
    }
}
#endif
