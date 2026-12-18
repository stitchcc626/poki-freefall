import SwiftUI
import WebKit

/// An in-app sandbox browser opened from the chat's More menu. It is a plain WKWebView with its
/// own address bar, back/forward and reload, using the app's shared website data store so a login
/// done here is available to the browser tools too.
struct SandboxBrowserView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var model = SandboxBrowserModel()

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Button { model.webView.goBack() } label: { Image(systemName: "chevron.left") }
                        .disabled(!model.canGoBack)
                        .accessibilityLabel(Text("Back"))
                    Button { model.webView.goForward() } label: { Image(systemName: "chevron.right") }
                        .disabled(!model.canGoForward)
                        .accessibilityLabel(Text("Forward"))
                    TextField("Search or enter address", text: $address)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                        .onSubmit { model.load(address) }
                        .padding(.vertical, 6).padding(.horizontal, 10)
                        .background(Color(.secondarySystemBackground), in: Capsule())
                    if model.isLoading {
                        Button { model.webView.stopLoading() } label: { Image(systemName: "xmark") }
                            .accessibilityLabel(Text("Stop"))
                    } else {
                        Button { model.load(address) } label: { Image(systemName: "arrow.clockwise") }
                            .accessibilityLabel(Text("Go"))
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                if model.isLoading { ProgressView(value: min(max(model.progress, 0), 1)) }
                SandboxWebView(webView: model.webView)
            }
            .navigationTitle(model.title.isEmpty ? AppLocalization.text(LocalizedStringResource("Sandbox Browser")) : model.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Close") { dismiss() } } }
            .onChange(of: model.urlString) { _, value in
                if !value.isEmpty { address = value }
            }
        }
    }
}

@MainActor
@Observable
final class SandboxBrowserModel: NSObject, WKNavigationDelegate {
    let webView: WKWebView
    var title = ""
    var urlString = ""
    var isLoading = false
    var progress = 0.0
    var canGoBack = false
    var canGoForward = false
    private var observations: [NSKeyValueObservation] = []

    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        webView = WKWebView(frame: .zero, configuration: config)
        super.init()
        webView.navigationDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        observations = [
            webView.observe(\.title, options: [.new]) { [weak self] view, _ in
                let value = view.title ?? ""
                Task { @MainActor in self?.title = value }
            },
            webView.observe(\.url, options: [.new]) { [weak self] view, _ in
                let value = view.url?.absoluteString ?? ""
                Task { @MainActor in self?.urlString = value }
            },
            webView.observe(\.estimatedProgress, options: [.new]) { [weak self] view, _ in
                let value = view.estimatedProgress
                Task { @MainActor in self?.progress = value }
            },
        ]
    }

    func load(_ input: String) {
        let raw = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return }
        let candidate: String
        if raw.contains("://") { candidate = raw }
        else if raw.contains(".") && !raw.contains(" ") { candidate = "https://" + raw }
        else {
            var components = URLComponents(string: "https://www.bing.com/search")!
            components.queryItems = [URLQueryItem(name: "q", value: raw)]
            candidate = components.url?.absoluteString ?? "https://www.bing.com"
        }
        guard let url = URL(string: candidate) else { return }
        webView.load(URLRequest(url: url))
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        isLoading = true
        syncNavigation()
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        syncNavigation()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isLoading = false
        syncNavigation()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        isLoading = false
        syncNavigation()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        isLoading = false
        syncNavigation()
    }

    private func syncNavigation() {
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
        if let url = webView.url?.absoluteString, !url.isEmpty { urlString = url }
        if let pageTitle = webView.title, !pageTitle.isEmpty { title = pageTitle }
    }
}

struct SandboxWebView: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}