import SwiftUI
import WebKit

/// The same bundled, offline story is used in Chrome and the App Clip.
struct StoryView: UIViewRepresentable {
    let batches: [BookBatch]
    var started: ContinuousClock.Instant? = nil

    var onCover: (() -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.userContentController.add(context.coordinator, name: "printRecap")
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.isOpaque = false
        view.scrollView.isScrollEnabled = false
        if let url = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "Story") {
            view.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        }
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        context.coordinator.onCover = onCover
        context.coordinator.batches = batches
        context.coordinator.started = started
        context.coordinator.flush(view)
    }

    @MainActor final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var batches: [BookBatch] = []
        var started: ContinuousClock.Instant?
        var onCover: (() -> Void)?
        #if RECAP_CLIP
            private let isAppClip = true
        #else
            private let isAppClip = false
        #endif
        private var sent = 0
        private var ready = false

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            ready = true
            sent = 0
            flush(webView)
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            ready = false
            webView.reload()
        }

        func flush(_ view: WKWebView) {
            guard ready else { return }
            while sent < batches.count {
                guard let data = try? JSONEncoder().encode(batches[sent]) else { return }
                let notify = sent == 0 ? onCover : nil
                let preview = sent == 0 ? started : nil
                view.callAsyncJavaScript("return window.addBatch(JSON.parse(batch), isAppClip)",
                    arguments: ["batch": String(decoding: data, as: UTF8.self), "isAppClip": isAppClip], in: nil, in: .page,
                    completionHandler: { result in
                        if case .success = result { notify?() }
                        #if DEBUG
                        switch result {
                        case .success:
                            if let preview {
                                print("[TransferLab] 表紙の描画準備完了", preview.duration(to: .now))
                            }
                        case .failure(let error):
                            print("[TransferLab] 再生エラー", error.localizedDescription)
                        }
                        #endif
                    })
                sent += 1
            }
        }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let view = message.webView, message.frameInfo.isMainFrame else { return }
            let printer = UIPrintInteractionController.shared
            if let encoded = message.body as? String, let pdf = Data(base64Encoded: encoded) {
                printer.printingItem = pdf
            } else {
                printer.printFormatter = view.viewPrintFormatter()
            }
            printer.present(animated: true)
        }
    }
}
