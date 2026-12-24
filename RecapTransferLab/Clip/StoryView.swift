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

struct CurlStory: UIViewControllerRepresentable {
    let batches: [BookBatch]
    let started: ContinuousClock.Instant?
    let onCover: (() -> Void)?

    func makeUIViewController(context: Context) -> CurlReader { CurlReader() }

    func updateUIViewController(_ controller: CurlReader, context: Context) {
        controller.receive(batches, started: started, onCover: onCover)
    }
}

final class CurlReader: UIPageViewController, UIPageViewControllerDataSource,
    UIPageViewControllerDelegate
{
    private var batches: [BookBatch] = []
    private var pages = [0]
    private var cache: [Int: Leaf] = [:]
    private var current = 0
    private var turning = false

    init() {
        super.init(transitionStyle: .pageCurl, navigationOrientation: .horizontal,
            options: [.spineLocation: SpineLocation.min.rawValue])
    }

    // Batches are append-only within a session. Keep the live cover in place.
    func receive(_ incoming: [BookBatch], started: ContinuousClock.Instant?, onCover: (() -> Void)?) {
        guard incoming.count > batches.count, let last = incoming.last else { return }
        leaf(0).receive(incoming, started: started, onCover: onCover)
        batches = incoming
        guard last.offset + last.books.count == last.total else { return }
        let ranked = batches.contains { $0.books.contains { $0.ranking?.isEmpty == false } }
        pages = ranked ? [0, 1, 3, 4, 5] : [0, 1, 3, 4]
        _ = leaf(1)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 0.98, green: 0.965, blue: 0.925, alpha: 1)
        delegate = self
        dataSource = self
        setViewControllers([leaf(0)], direction: .forward, animated: false)
        settle()
    }

    private func leaf(_ index: Int) -> Leaf {
        if let cached = cache[index] { return cached }
        let page = Leaf()
        cache[index] = page
        page.index = index
        page.onReady = { [weak self, weak page] in
            if self?.current == index { page?.enter(from: 0) }
        }
        page.onTurn = { [weak self] delta in
            guard let self, current == index, !turning, pages.indices.contains(index + delta)
            else { return }
            let next = leaf(index + delta)
            guard next.ready else { return }
            turning = true
            setViewControllers([next], direction: delta > 0 ? .forward : .reverse,
                animated: true) { [weak self] _ in self?.settle() }
        }
        page.prepare(step: pages[index])
        page.receive(batches)
        return page
    }

    private func settle() {
        turning = false
        guard let visible = viewControllers?.first as? Leaf else { return }
        if current != visible.index {
            let previous = current
            cache[current]?.leave()
            current = visible.index
            visible.enter(from: previous)
            UISelectionFeedbackGenerator().selectionChanged()
        }
        // Shelf and favorite share a DOM. Let the WebView handle that inner transition.
        for gesture in gestureRecognizers {
            gesture.isEnabled = current != 1 && !(gesture is UITapGestureRecognizer)
        }
        cache = cache.filter { abs($0.key - current) <= 1 }
        for index in [current - 1, current + 1] where pages.indices.contains(index) {
            _ = leaf(index)
        }
    }

    func pageViewController(_ pageViewController: UIPageViewController,
        viewControllerBefore viewController: UIViewController) -> UIViewController? {
        neighbor(viewController, -1)
    }

    func pageViewController(_ pageViewController: UIPageViewController,
        viewControllerAfter viewController: UIViewController) -> UIViewController? {
        neighbor(viewController, 1)
    }

    private func neighbor(_ controller: UIViewController, _ delta: Int) -> UIViewController? {
        guard let page = controller as? Leaf, page.index == current,
            let next = cache[current + delta], next.ready else { return nil }
        return next
    }

    func pageViewController(_ pageViewController: UIPageViewController,
        willTransitionTo pendingViewControllers: [UIViewController]) {
        turning = true
    }

    func pageViewController(_ pageViewController: UIPageViewController,
        didFinishAnimating finished: Bool, previousViewControllers: [UIViewController],
        transitionCompleted completed: Bool) {
        settle()
    }
}

private final class Leaf: UIViewController {
    var index = 0
    var onTurn: ((Int) -> Void)?
    var onReady: (() -> Void)?
    var ready = false
    private let coordinator = StoryView.Coordinator()
    private let bridge = Bridge()

    func receive(_ batches: [BookBatch], started: ContinuousClock.Instant? = nil, onCover: (() -> Void)? = nil) {
        coordinator.batches = batches
        coordinator.started = started
        coordinator.onCover = onCover
        if let web = view as? WKWebView { coordinator.flush(web) }
    }

    func prepare(step: Int) {
        bridge.leaf = self
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(bridge, name: "curl")
        config.userContentController.add(coordinator, name: "printRecap")
        config.userContentController.addUserScript(WKUserScript(
            source: "window.curlPage = \(step)", injectionTime: .atDocumentStart,
            forMainFrameOnly: true))
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = coordinator
        web.scrollView.isScrollEnabled = false
        web.isOpaque = false
        view = web
        if let url = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "Story") {
            web.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        }
    }

    func enter(from previous: Int) {
        (view as? WKWebView)?.evaluateJavaScript("window.enterPage?.(\(previous))")
    }
    func leave() { (view as? WKWebView)?.evaluateJavaScript("window.leavePage?.()") }

    private final class Bridge: NSObject, WKScriptMessageHandler {
        weak var leaf: Leaf?
        func userContentController(_ controller: WKUserContentController,
            didReceive message: WKScriptMessage) {
            guard message.frameInfo.isMainFrame else { return }
            if let delta = message.body as? Int, delta == 1 || delta == -1 {
                leaf?.onTurn?(delta)
            } else if message.body as? String == "ready" {
                leaf?.ready = true
                leaf?.onReady?()
            }
        }
    }
}
