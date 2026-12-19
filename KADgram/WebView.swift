import SwiftUI
import WebKit

struct WebView: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        // Persistent login: use the default on-disk website data store
        // (cookies/localStorage/IndexedDB survive app restarts).
        // Never use .nonPersistent() here or Firebase Auth would log out.
        configuration.websiteDataStore = .default()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        // Allow camera/mic for voice & video calls inside the web app.
        if #available(iOS 15.0, *) {
            configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        }

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.scrollView.bounces = false
        webView.isOpaque = false
        webView.backgroundColor = UIColor(red: 25 / 255, green: 8 / 255, blue: 63 / 255, alpha: 1)
        WebViewStore.shared.webView = webView
        webView.load(URLRequest(url: WebViewStore.shared.pendingURL ?? url))
        WebViewStore.shared.pendingURL = nil
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            // Give the web layer the VoIP token once it can receive it.
            CallManager.shared.injectTokenIntoWeb()
        }

        // Grant camera/microphone permission requests from kadgram.pages.dev
        // (the system still shows the iOS permission prompt using the
        //  usage strings in Info.plist).
        @available(iOS 15.0, *)
        func webView(
            _ webView: WKWebView,
            requestMediaCapturePermissionFor origin: WKSecurityOrigin,
            initiatedByFrame frame: WKFrameInfo,
            type: WKMediaCaptureType,
            decisionHandler: @escaping (WKPermissionDecision) -> Void
        ) {
            decisionHandler(.grant)
        }
    }
}
