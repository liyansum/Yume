import SwiftUI
@preconcurrency import WebKit
import QuartzCore
import YumeApplication
import YumeDomain
import YumeEngineHost

struct GamePlayerView: View {
    let session: GamePlaySession
    let suspended: Bool
    let onResume: () -> Void
    let onClose: () -> Void
    let onLog: (_ message: String, _ isError: Bool, _ metadata: [String: String]) -> Void

    @State private var loadFailed = false
    @State private var restartRequired = false
    @State private var controls = PlayerInput()
    @State private var confirmExit = false
    @State private var failureDetail = ""
    @AppStorage("controls.opacity") private var opacity = 0.78
    @AppStorage("controls.scale") private var scale = 1.0
    @AppStorage("controls.virtual.enabled") private var virtualControlsEnabled = true
    @AppStorage("controls.haptics.enabled") private var hapticsEnabled = true

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()

            playerContent
                .ignoresSafeArea()

            if loadFailed {
                ContentUnavailableView(
                    "player.loadFailure.title",
                    systemImage: "exclamationmark.triangle",
                    description: Text(LocalizedStringKey(restartRequired ? "player.restartRequired.message" : "player.loadFailure.message"))
                )
                .foregroundStyle(.white)
                .padding()
            }

            if showsVirtualControls {
                GameVirtualControls(engine: session.content.game.engine.id.rawValue, scale: scale) { key, down in
                    controls.set(key, down)
                    if down && hapticsEnabled { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
                }
                .opacity(opacity)
            }
        }
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 0) {
                if !loadFailed {
                    Button {
                        controls.release()
                        virtualControlsEnabled.toggle()
                    } label: {
                        Image(systemName: virtualControlsEnabled ? "gamecontroller.fill" : "gamecontroller")
                            .frame(width: 46, height: 44)
                    }
                    .accessibilityLabel("controls.virtual")
                    Menu {
                        Picker("controls.scale", selection: $scale) {
                            Text("85%").tag(0.85)
                            Text("100%").tag(1.0)
                            Text("115%").tag(1.15)
                        }
                        Picker("controls.opacity", selection: $opacity) {
                            Text("45%").tag(0.45)
                            Text("78%").tag(0.78)
                            Text("100%").tag(1.0)
                        }
                        Toggle("controls.haptics", isOn: $hapticsEnabled)
                    } label: {
                        Image(systemName: "slider.horizontal.3").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("controls.input.title")
                }
                Button {
                    controls.release()
                    if loadFailed { onClose() } else { confirmExit = true }
                } label: {
                    Image(systemName: "xmark").frame(width: 46, height: 44)
                }
                .accessibilityLabel("player.close")
                .confirmationDialog("player.exit.confirm", isPresented: $confirmExit, titleVisibility: .visible) {
                    Button("player.close", role: .destructive, action: onClose)
                    Button("common.cancel", role: .cancel) {}
                }
            }
            .font(.body.weight(.semibold))
            .foregroundStyle(.white)
            .background(.black.opacity(0.54), in: Capsule())
            .padding(8)
        }
        .onChange(of: suspended) { _, paused in if paused { controls.release() } }
        .overlay(alignment: .bottom) {
            if loadFailed && !failureDetail.isEmpty {
                Text(failureDetail).font(.caption.monospaced()).foregroundStyle(.white)
                    .lineLimit(4).padding().textSelection(.enabled)
            }
        }
        .overlay(alignment: .bottom) {
            if suspended {
                suspensionOverlay
            }
        }
        .persistentSystemOverlays(.hidden)
        .onAppear {
            onLog(
                "player.view.appeared",
                false,
                ["gameID": session.content.game.id.rawValue.uuidString]
            )
        }
        .onChange(of: loadFailed) { _, failed in
            if failed {
                onLog(
                    "player.view.load-failed",
                    true,
                    ["gameID": session.content.game.id.rawValue.uuidString]
                )
            }
        }
        .onDisappear {
            onLog(
                "player.view.disappeared",
                false,
                ["gameID": session.content.game.id.rawValue.uuidString]
            )
        }
    }

    private var showsVirtualControls: Bool {
        guard virtualControlsEnabled, !loadFailed, !suspended else { return false }
        switch session.launchPlan.kind {
        case .web, .embeddedWebRuntime, .hostedRuntime:
            return true
        default:
            return false
        }
    }

    private func recordRuntimeLog(_ message: String, _ isError: Bool, _ metadata: [String: String]) {
        if metadata["requiresRestart"] == "true" || metadata["code"] == "runtime.stop-timeout" {
            restartRequired = true
        }
        if isError {
            let detail = metadata["code"] ?? metadata["error"] ?? message
            Task { @MainActor in
                if failureDetail.isEmpty || message == "native.failed" { failureDetail = String(detail.prefix(300)) }
            }
        }
        onLog(message, isError, metadata)
    }

    @ViewBuilder
    private var playerContent: some View {
        switch session.launchPlan.kind {
        case .web:
                RestrictedWebGameView(
                    location: session.content,
                    mode: .game,
                    suspended: suspended,
                    controls: controls,
                    onLog: recordRuntimeLog,
                    loadFailed: $loadFailed
            )
        case let .embeddedWebRuntime(runtimeIdentifier):
            if runtimeIdentifier == "ruffle-web",
               let movie = session.content.runtimeEntryPoint,
               let runtimeRoot = RuffleRuntimeResources.rootURL {
                RestrictedWebGameView(
                    location: session.content,
                    mode: .ruffle(runtimeRoot: runtimeRoot, movie: movie),
                    suspended: suspended,
                    controls: controls,
                    onLog: recordRuntimeLog,
                    loadFailed: $loadFailed
                )
            } else {
                RuntimeUnavailablePlayerView(loadFailed: $loadFailed)
            }
        case let .hostedRuntime(runtimeIdentifier):
            NativeRuntimePlayerView(
                playSession: session,
                runtimeIdentifier: runtimeIdentifier,
                suspended: suspended,
                controls: controls,
                onLog: recordRuntimeLog,
                loadFailed: $loadFailed
            )
        case .notPlanned:
            RuntimeUnavailablePlayerView(loadFailed: $loadFailed)
        }
    }

    private var suspensionOverlay: some View {
        VStack(spacing: 14) {
            Label("player.suspended.title", systemImage: "pause.circle.fill")
                .font(.headline)
            Button(action: onResume) {
                Label("player.resume", systemImage: "play.fill")
                    .frame(minWidth: 140, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
        .padding(24)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
        .padding(24)
    }
}

private struct RestrictedWebGameView: UIViewRepresentable {
    let location: GameContentLocation
    let mode: WebPlayerMode
    let suspended: Bool
    let controls: PlayerInput
    let onLog: (_ message: String, _ isError: Bool, _ metadata: [String: String]) -> Void
    @Binding var loadFailed: Bool

    static let mediaPauseFallbackScript = """
    document.querySelectorAll('video,audio').forEach(m => m.pause());
    """

    static func lifecycleScript(suspended: Bool) -> String {
        suspended
            ? "window.dispatchEvent(new Event('blur')); document.dispatchEvent(new CustomEvent('yumepause'));"
            : "window.dispatchEvent(new Event('focus')); document.dispatchEvent(new CustomEvent('yumeresume'));"
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(
            loadFailed: $loadFailed,
            onLog: onLog,
            game: location.game,
            runtime: mode.runtimeIdentifier
        )
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        configuration.defaultWebpagePreferences.preferredContentMode = .mobile
        configuration.preferences.isElementFullscreenEnabled = true
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        let storageBridge = GameLocalStorageBridge(saveRootURL: location.saveRootURL)
        configuration.userContentController.add(storageBridge, name: GameLocalStorageBridge.messageName)
        configuration.userContentController.addUserScript(storageBridge.bootstrapScript())
        let diagnosticsBridge = WebDiagnosticsBridge(onMessage: context.coordinator.handleWebMessage)
        configuration.userContentController.add(
            diagnosticsBridge,
            name: WebDiagnosticsBridge.messageName
        )
        configuration.userContentController.addUserScript(diagnosticsBridge.bootstrapScript(engineID: location.game.engine.id.rawValue))
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        controls.output = { [weak webView, weak coordinator = context.coordinator] key, pressed in
            guard let webView, let coordinator, !coordinator.isSuspended || !pressed else { return }
            let script = "window.__yumeSetKey?.(\(key), \(pressed ? "true" : "false"));"
            coordinator.sendInput(script, keyCode: key, webView: webView)
        }
        webView.isOpaque = false
        webView.backgroundColor = .black
        webView.scrollView.backgroundColor = .black
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.allowsBackForwardNavigationGestures = false
        webView.allowsLinkPreview = false
        webView.scrollView.isScrollEnabled = false
        if #available(iOS 16.4, *) {
            webView.isInspectable = false
        }

        context.coordinator.startLocalServerAndLoad(
            webView,
            location: location,
            mode: mode
        )
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        if suspended != context.coordinator.isSuspended {
            context.coordinator.isSuspended = suspended
            webView.setAllMediaPlaybackSuspended(suspended) {}
            if suspended {
                webView.evaluateJavaScript(Self.mediaPauseFallbackScript)
            }
            webView.evaluateJavaScript(Self.lifecycleScript(suspended: suspended))
        }

    }

    static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.configuration.userContentController.removeAllScriptMessageHandlers()
        webView.evaluateJavaScript("window.dispatchEvent(new Event('pagehide'));")
        coordinator.stopLocalServer()
    }

    final class Coordinator: NSObject, WKNavigationDelegate, @unchecked Sendable {
        @Binding private var loadFailed: Bool
        private let onLog: (_ message: String, _ isError: Bool, _ metadata: [String: String]) -> Void
        private let baseMetadata: [String: String]
        private var navigationStartedAt: CFTimeInterval?
        private var webMessageCount = 0
        private var localServer: LocalGameHTTPServer?
        private var allowedOrigin: String?
        private var runtimeRoutePrefix: String?
        private weak var hostedWebView: WKWebView?
        var isSuspended = false

        init(
            loadFailed: Binding<Bool>,
            onLog: @escaping (_ message: String, _ isError: Bool, _ metadata: [String: String]) -> Void,
            game: ImportedGame,
            runtime: String
        ) {
            _loadFailed = loadFailed
            self.onLog = onLog
            self.baseMetadata = [
                "gameID": game.id.rawValue.uuidString,
                "engine": game.engine.id.rawValue,
                "runtime": runtime
            ]
        }

        func handleWebMessage(_ kind: String, _ message: String, _ details: [String: String]) {
            webMessageCount += 1
            let isError = kind == "error"
                || kind == "unhandled-rejection"
                || kind == "console-error" || kind == "resource-error"
                || kind == "context-lost" || kind == "storage-error"
            var values = details
            values["sequence"] = String(webMessageCount)
            onLog("web.\(kind)", isError || kind == "runtime-failed", metadata(values, message: message))
            if kind == "runtime-failed" { loadFailed = true }
        }

        func handleResourceError(_ message: String, path: String) {
            onLog("web.resource-failed", true, metadata(["path": path], message: message))
        }

        func handleResourceAccess(
            path: String,
            mimeType: String,
            bytes: Int64,
            requestCount: UInt64,
            totalBytes: UInt64
        ) {
            onLog(
                "web.resource-served",
                false,
                metadata([
                    "path": path,
                    "mime": mimeType,
                    "bytes": String(bytes),
                    "requestCount": String(requestCount),
                    "totalBytes": String(totalBytes)
                ])
            )
        }

        func sendInput(_ script: String, keyCode: Int, webView: WKWebView) {
            let startedAt = CACurrentMediaTime()
            webView.evaluateJavaScript(script) { [weak self] _, error in
                guard let self else { return }
                self.onLog(
                    "web.input-dispatched",
                    error != nil,
                    self.metadata([
                        "keyCode": String(keyCode),
                        "elapsedMs": String(format: "%.2f", (CACurrentMediaTime() - startedAt) * 1_000),
                        "error": error.map { String(describing: $0) } ?? "none"
                    ])
                )
            }
        }

        func startLocalServerAndLoad(
            _ webView: WKWebView,
            location: GameContentLocation,
            mode: WebPlayerMode
        ) {
            hostedWebView = webView
            let additionalRoots: [String: URL]
            switch mode {
            case .game:
                runtimeRoutePrefix = nil
                additionalRoots = [:]
            case let .ruffle(runtimeRoot, _):
                // A fixed route such as /runtime can shadow a real directory
                // in the imported Flash game. Use a per-session namespace so
                // the movie URL always stays rooted in game content.
                let prefix = "__yume_runtime_\(UUID().uuidString.lowercased())"
                runtimeRoutePrefix = prefix
                additionalRoots = [prefix: runtimeRoot]
            }
            do {
                let server = try LocalGameHTTPServer(
                    rootURL: location.rootURL,
                    additionalRoots: additionalRoots,
                    onError: { [weak self] message, path in
                        DispatchQueue.main.async {
                            self?.handleResourceError(message, path: path)
                        }
                    },
                    onAccess: { [weak self] path, mimeType, bytes, requestCount, totalBytes in
                        DispatchQueue.main.async {
                            self?.handleResourceAccess(
                                path: path,
                                mimeType: mimeType,
                                bytes: bytes,
                                requestCount: requestCount,
                                totalBytes: totalBytes
                            )
                        }
                    }
                )
                localServer = server
                server.start { [weak self] result in
                    Task { @MainActor in
                        guard let self, let webView = self.hostedWebView else { return }
                        switch result {
                        case let .success(baseURL):
                            self.allowedOrigin = Self.origin(of: baseURL)
                            self.onLog(
                                "web.loopback-ready",
                                false,
                                self.metadata(["origin": self.allowedOrigin ?? "unknown"])
                            )
                            self.installNetworkBlockerAndLoad(
                                webView,
                                location: location,
                                mode: mode,
                                baseURL: baseURL
                            )
                        case let .failure(error):
                            self.onLog(
                                "web.loopback-failed",
                                true,
                                self.metadata(["error": String(describing: error)])
                            )
                            self.loadFailed = true
                        }
                    }
                }
            } catch {
                onLog(
                    "web.loopback-create-failed",
                    true,
                    metadata(["error": String(describing: error)])
                )
                loadFailed = true
            }
        }

        func stopLocalServer() {
            onLog("web.stopped", false, baseMetadata)
            localServer?.stop()
            localServer = nil
            allowedOrigin = nil
            runtimeRoutePrefix = nil
            hostedWebView = nil
        }

        private func installNetworkBlockerAndLoad(
            _ webView: WKWebView,
            location: GameContentLocation,
            mode: WebPlayerMode,
            baseURL: URL
        ) {
            guard let port = baseURL.port else {
                onLog("web.loopback-port-missing", true, baseMetadata)
                loadFailed = true
                return
            }
            let rules = """
            [
              {"trigger":{"url-filter":"^(https?|wss?|file)://"},"action":{"type":"block"}},
              {"trigger":{"url-filter":"^http://127[.]0[.]0[.]1:\(port)/"},"action":{"type":"ignore-previous-rules"}}
            ]
            """
            WKContentRuleListStore.default().compileContentRuleList(
                forIdentifier: "yume-loopback-network-policy-v2-\(port)",
                encodedContentRuleList: rules
            ) { [weak self, weak webView] ruleList, error in
                Task { @MainActor in
                    guard let self, let webView, self.hostedWebView === webView,
                          self.localServer != nil, error == nil, let ruleList else {
                        if let self {
                            self.onLog(
                                "web.network-policy-failed",
                                true,
                                self.metadata(["error": String(describing: error)])
                            )
                        }
                        self?.loadFailed = true
                        return
                    }
                    webView.configuration.userContentController.add(ruleList)
                    self.onLog("web.network-policy-ready", false, self.baseMetadata)
                    self.load(
                        webView,
                        location: location,
                        mode: mode,
                        baseURL: baseURL
                    )
                }
            }
        }

        private func load(
            _ webView: WKWebView,
            location: GameContentLocation,
            mode: WebPlayerMode,
            baseURL: URL
        ) {
            let url: URL?
            switch mode {
            case .game:
                guard let entryPoint = location.webEntryPoint else {
                    onLog("web.entry-point-missing", true, baseMetadata)
                    loadFailed = true
                    return
                }
                url = Self.url(for: entryPoint, relativeTo: baseURL)
            case let .ruffle(_, movie):
                guard let runtimeRoutePrefix else {
                    onLog("web.runtime-route-missing", true, baseMetadata)
                    loadFailed = true
                    return
                }
                let movieURL = Self.url(
                    for: movie,
                    relativeTo: baseURL
                ).absoluteString
                var components = URLComponents(
                    url: URL(
                        string: "\(runtimeRoutePrefix)/index.html",
                        relativeTo: baseURL
                    )!.absoluteURL,
                    resolvingAgainstBaseURL: false
                )
                components?.queryItems = [URLQueryItem(name: "movie", value: movieURL)]
                url = components?.url
            }
            guard let url else {
                onLog("web.url-construction-failed", true, baseMetadata)
                loadFailed = true
                return
            }
            onLog("web.navigation-requested", false, metadata(["url": url.absoluteString]))
            webView.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData))
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
        ) {
            guard let url = navigationAction.request.url else {
                decisionHandler(.cancel)
                return
            }
            let allowed = url.absoluteString == "about:blank"
                || Self.origin(of: url) == allowedOrigin
            if !allowed {
                onLog("web.navigation-blocked", false, metadata(["url": url.absoluteString]))
            }
            decisionHandler(allowed ? .allow : .cancel)
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            navigationStartedAt = CACurrentMediaTime()
            onLog("web.navigation-started", false, metadata(["url": webView.url?.absoluteString ?? "unknown"]))
        }

        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            onLog(
                "web.navigation-committed",
                false,
                metadata([
                    "url": webView.url?.absoluteString ?? "unknown",
                    "progress": String(format: "%.3f", webView.estimatedProgress)
                ])
            )
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            let elapsed = navigationStartedAt.map { CACurrentMediaTime() - $0 }
            onLog("web.navigation-finished", false, metadata([
                "url": webView.url?.absoluteString ?? "unknown",
                "title": webView.title ?? "",
                "elapsedMs": elapsed.map { String(format: "%.2f", $0 * 1_000) } ?? "unknown",
                "progress": String(format: "%.3f", webView.estimatedProgress)
            ]))
            webView.evaluateJavaScript("""
                ({readyState: document.readyState,
                  bodyChildren: document.body?.children.length ?? -1,
                  canvasCount: document.querySelectorAll('canvas').length,
                  canvasSizes: Array.from(document.querySelectorAll('canvas')).slice(0, 8).map(c => `${c.width}x${c.height}`),
                  imageCount: document.images.length,
                  completeImages: Array.from(document.images).filter(i => i.complete).length,
                  scripts: document.scripts.length,
                  href: location.href})
                """) { [weak self] value, error in
                guard let self else { return }
                self.onLog(
                    "web.document-snapshot",
                    error != nil,
                    self.metadata(["snapshot": String(describing: value ?? "none"),
                                   "error": error.map { String(describing: $0) } ?? "none"])
                )
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
            onLog("web.navigation-failed", true, metadata(["error": String(describing: error)]))
            loadFailed = true
        }

        func webView(
            _ webView: WKWebView,
            didFailProvisionalNavigation navigation: WKNavigation!,
            withError error: any Error
        ) {
            onLog("web.provisional-navigation-failed", true, metadata(["error": String(describing: error)]))
            loadFailed = true
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            onLog("web.content-process-terminated", true, baseMetadata)
            loadFailed = true
        }

        private func metadata(
            _ additional: [String: String] = [:],
            message: String? = nil
        ) -> [String: String] {
            var result = baseMetadata
            additional.forEach { result[$0.key] = String($0.value.prefix(4_000)) }
            if let message { result["detail"] = String(message.prefix(4_000)) }
            return result
        }

        private static func origin(of url: URL) -> String? {
            guard let scheme = url.scheme?.lowercased(),
                  let host = url.host?.lowercased(),
                  let port = url.port
            else { return nil }
            return "\(scheme)://\(host):\(port)"
        }

        private static func url(
            for relativePath: StorageRelativePath,
            relativeTo baseURL: URL
        ) -> URL {
            relativePath.rawValue
                .split(separator: "/", omittingEmptySubsequences: false)
                .reduce(baseURL) { partial, component in
                    partial.appendingPathComponent(String(component), isDirectory: false)
                }
        }
    }
}

private enum WebPlayerMode: Equatable {
    case game
    case ruffle(runtimeRoot: URL, movie: StorageRelativePath)
}

private extension WebPlayerMode {
    var runtimeIdentifier: String {
        switch self {
        case .game: "restricted-web"
        case .ruffle: "ruffle-web"
        }
    }
}

private enum RuffleRuntimeResources {
    static var rootURL: URL? {
        let candidates = [
            Bundle.main.resourceURL?
                .appendingPathComponent("Runtimes", isDirectory: true)
                .appendingPathComponent("Ruffle", isDirectory: true),
            Bundle.main.url(forResource: "index", withExtension: "html")?.deletingLastPathComponent()
        ].compactMap { $0 }
        return candidates.first {
            FileManager.default.fileExists(atPath: $0.appendingPathComponent("ruffle.js").path)
                && FileManager.default.fileExists(atPath: $0.appendingPathComponent("index.html").path)
        }
    }
}

private struct RuntimeUnavailablePlayerView: View {
    @Binding var loadFailed: Bool

    var body: some View {
        Color.black
            .task { loadFailed = true }
    }
}

private struct NativeRuntimePlayerView: UIViewRepresentable {
    let playSession: GamePlaySession
    let runtimeIdentifier: String
    let suspended: Bool
    let controls: PlayerInput
    let onLog: (_ message: String, _ isError: Bool, _ metadata: [String: String]) -> Void
    @Binding var loadFailed: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(
            loadFailed: $loadFailed,
            onLog: onLog,
            game: playSession.content.game,
            runtimeIdentifier: runtimeIdentifier
        )
    }

    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        container.backgroundColor = .black
        do {
            let content = playSession.content
            let prepared = PreparedGame(
                gameID: content.game.id,
                engineID: content.game.engine.id,
                contentRootURL: content.rootURL,
                saveRootURL: content.saveRootURL,
                derivedRootURL: content.derivedRootURL,
                logRootURL: content.logRootURL,
                rtpMountRoots: playSession.rtpMountRoots
            )
            onLog("native.create-requested", false, ["runtime": runtimeIdentifier])
            let runtime = try NativeRuntimeSession(
                runtimeIdentifier: runtimeIdentifier,
                game: prepared,
                context: EngineContext(
                    sessionID: playSession.id,
                    localeIdentifier: Locale.current.identifier,
                    networkingAllowed: false
                )
            )
            context.coordinator.install(runtime: runtime, in: container)
            controls.output = { [weak coordinator = context.coordinator] key, pressed in
                if let action = PlayerInput.action(key) { coordinator?.sendButton(action, pressed: pressed) }
            }
        } catch {
            onLog(
                "native.create-failed",
                true,
                [
                    "error": String(describing: error),
                    "requiresRestart": (error as? NativeRuntimeHostError) == .processRequiresRestart ? "true" : "false",
                    "runtime": runtimeIdentifier,
                    "gameID": playSession.content.game.id.rawValue.uuidString,
                    "engine": playSession.content.game.engine.id.rawValue
                ]
            )
            loadFailed = true
            onLog("native.released", false, ["reason": "creation-failed"])
        }
        return container
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.setSuspended(suspended)
    }

    static func dismantleUIView(_ view: UIView, coordinator: Coordinator) {
        coordinator.stop()
        view.subviews.forEach { $0.removeFromSuperview() }
    }

    @MainActor
    final class Coordinator {
        @Binding private var loadFailed: Bool
        private let onLog: (_ message: String, _ isError: Bool, _ metadata: [String: String]) -> Void
        private var runtime: NativeRuntimeSession?
        private var eventTask: Task<Void, Never>?
        private var logTask: Task<Void, Never>?
        private var startTask: Task<Void, Never>?
        private var firstFrameWatchdog: Task<Void, Never>?
        private var isSuspended = false
        private var receivedFirstFrame = false
        private let baseMetadata: [String: String]

        init(
            loadFailed: Binding<Bool>,
            onLog: @escaping (_ message: String, _ isError: Bool, _ metadata: [String: String]) -> Void,
            game: ImportedGame,
            runtimeIdentifier: String
        ) {
            _loadFailed = loadFailed
            self.onLog = onLog
            self.baseMetadata = [
                "gameID": game.id.rawValue.uuidString,
                "engine": game.engine.id.rawValue,
                "runtime": runtimeIdentifier
            ]
        }

        func install(runtime: NativeRuntimeSession, in container: UIView) {
            self.runtime = runtime
            guard let gameView = runtime.nativeView() else {
                onLog("native.view-unavailable", true, baseMetadata)
                loadFailed = true
                Task {
                    await runtime.stop()
                    onLog("native.released", false, baseMetadata)
                }
                self.runtime = nil
                return
            }
            gameView.removeFromSuperview()
            gameView.frame = container.bounds
            gameView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            container.insertSubview(gameView, at: 0)
            onLog("native.view-attached", false, baseMetadata)

            eventTask = Task { @MainActor [weak self] in
                for await event in runtime.events {
                    guard let self else { return }
                    switch event {
                    case .started:
                        onLog("native.started", false, baseMetadata)
                    case .firstFrame:
                        receivedFirstFrame = true
                        firstFrameWatchdog?.cancel()
                        onLog("native.first-frame", false, baseMetadata)
                    case .paused:
                        onLog("native.paused", false, baseMetadata)
                    case .resumed:
                        onLog("native.resumed", false, baseMetadata)
                    case .stopped:
                        onLog("native.stopped", false, baseMetadata)
                        if self.runtime != nil {
                            if !receivedFirstFrame {
                                onLog("native.exited-before-first-frame", true, baseMetadata)
                                loadFailed = true
                            }
                            stopRuntimeAfterFailure()
                        }
                    case let .warning(code):
                        onLog("native.warning", code == "runtime.stop-timeout", metadata(["code": code]))
                    case let .failed(code):
                        onLog("native.failed", true, metadata(["code": code]))
                        loadFailed = true
                        stopRuntimeAfterFailure()
                    }
                }
            }
            logTask = Task { @MainActor [weak self] in
                for await record in runtime.logs {
                    guard let self else { return }
                    onLog(
                        "native.engine-log",
                        record.level == .error,
                        metadata([
                            "level": record.level.rawValue,
                            "source": record.subsystem,
                            "detail": record.message
                        ])
                    )
                }
            }
            startTask = Task { @MainActor [weak self] in
                do {
                    guard !Task.isCancelled else { return }
                    self?.onLog("native.start-requested", false, self?.baseMetadata ?? [:])
                    try await runtime.start()
                    if self?.isSuspended == true { await runtime.pause() }
                } catch {
                    self?.onLog(
                        "native.start-threw",
                        true,
                        self?.metadata(["error": String(describing: error)]) ?? [:]
                    )
                    self?.loadFailed = true
                    self?.stopRuntimeAfterFailure()
                    return
                }
                guard let self, self.runtime != nil else { return }
                firstFrameWatchdog = Task { @MainActor [weak self] in
                    // Background time is not startup time: a locked phone
                    // must not fail a game that correctly suspended rendering.
                    var activeSeconds = 0
                    while activeSeconds < 60 {
                        do { try await Task.sleep(for: .seconds(1)) } catch { return }
                        guard let self, !receivedFirstFrame else { return }
                        if !isSuspended { activeSeconds += 1 }
                    }
                    guard let self, !Task.isCancelled, !receivedFirstFrame else { return }
                    onLog("native.first-frame-timeout", true, baseMetadata)
                    loadFailed = true
                    stopRuntimeAfterFailure()
                }
            }
        }

        func setSuspended(_ suspended: Bool) {
            guard suspended != isSuspended, let runtime else { return }
            isSuspended = suspended
            if suspended { releaseButtons() }
            Task {
                if suspended { await runtime.pause() } else { await runtime.resume() }
            }
        }

        private var heldActions: Set<EngineInputAction> = []

        func sendButton(_ action: EngineInputAction, pressed: Bool) {
            guard let runtime, !isSuspended || !pressed else { return }
            if pressed { heldActions.insert(action) } else { heldActions.remove(action) }
            Task { await runtime.send(.button(action: action, pressed: pressed)) }
        }

        private func releaseButtons() {
            guard let runtime else { return }
            let actions = heldActions
            heldActions.removeAll()
            Task {
                for action in actions { await runtime.send(.button(action: action, pressed: false)) }
            }
        }

        func stop() {
            releaseButtons()
            stopRuntimeAfterFailure()
        }

        private func stopRuntimeAfterFailure() {
            firstFrameWatchdog?.cancel()
            firstFrameWatchdog = nil
            startTask?.cancel()
            startTask = nil
            guard let runtime else { return }
            self.runtime = nil
            let events = eventTask
            let logs = logTask
            // Drain the streams through provider stop/destroy. Cancelling
            // here used to discard stop-timeout and cleanup diagnostics.
            Task {
                onLog("native.stop-requested", false, baseMetadata)
                await runtime.stop()
                await events?.value
                await logs?.value
                onLog("native.released", false, baseMetadata)
                eventTask = nil
                logTask = nil
            }
        }

        private func metadata(_ additional: [String: String]) -> [String: String] {
            var result = baseMetadata
            additional.forEach { result[$0.key] = String($0.value.prefix(4_000)) }
            return result
        }
    }
}

// A state slot loses transitions when SwiftUI coalesces updates (notably
// diagonals). Deliver each edge directly and hold short taps for a poll.
@MainActor
private final class PlayerInput {
    var output: ((Int, Bool) -> Void)?
    private var held: [Int: CFTimeInterval] = [:]
    private var pending: [Int: Task<Void, Never>] = [:]

    func set(_ key: Int, _ pressed: Bool) {
        pending.removeValue(forKey: key)?.cancel()
        if pressed {
            if held[key] == nil { output?(key, true) }
            held[key] = CACurrentMediaTime()
        } else if let start = held[key] {
            let delay = max(0, 0.060 - (CACurrentMediaTime() - start))
            if delay == 0 || (37...40).contains(key) {
                lift(key)
            } else {
                pending[key] = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(delay))
                    if !Task.isCancelled { self?.lift(key) }
                }
            }
        }
    }

    private func lift(_ key: Int) {
        pending.removeValue(forKey: key)
        if held.removeValue(forKey: key) != nil { output?(key, false) }
    }

    func release() {
        for task in pending.values { task.cancel() }
        for key in Array(held.keys) { lift(key) }
    }

    static func action(_ key: Int) -> EngineInputAction? {
        switch key {
        case 38: .up
        case 40: .down
        case 37: .left
        case 39: .right
        case 90, 13: .confirm
        case 88, 27: .cancel
        case 16, 17: .fastForward
        case 81, 33: .pageUp
        case 87, 34: .pageDown
        case 32: .menu
        default: nil
        }
    }
}

private final class WebDiagnosticsBridge: NSObject, WKScriptMessageHandler {
    static let messageName = "yumeDiagnostics"

    private let onMessage: (_ kind: String, _ message: String, _ details: [String: String]) -> Void

    init(onMessage: @escaping (_ kind: String, _ message: String, _ details: [String: String]) -> Void) {
        self.onMessage = onMessage
    }

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        guard message.name == Self.messageName,
              let body = message.body as? [String: Any]
        else { return }
        let kind = String(describing: body["kind"] ?? "message")
        let detail = String(describing: body["message"] ?? "")
        var metadata: [String: String] = [:]
        for key in [
            "source", "line", "column", "stack", "readyState",
            "bodyChildren", "canvasCount", "imageCount", "userAgent",
            "viewport", "screen", "sequence", "scene", "sceneReady", "firstDraw"
        ] {
            if let value = body[key] {
                metadata[key] = String(String(describing: value).prefix(4_000))
            }
        }
        onMessage(kind, detail, metadata)
    }

    func bootstrapScript(engineID: String) -> WKUserScript {
        let engine = (try? JSONEncoder().encode(engineID)) ?? Data("\"unknown\"".utf8)
        let source = Bundle.main.url(forResource: "WebRuntimeSupport", withExtension: "js")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
            ?? "console.error('Yume WebRuntimeSupport.js missing');"
        return WKUserScript(
            source: "window.__yumeEngineID = \(String(decoding: engine, as: UTF8.self));\n" + source,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        )
    }

}

private struct GameVirtualControls: View {
    let engine: String
    let scale: Double
    let send: (Int, Bool) -> Void

    private var novel: Bool {
        ["renpy", "kirikiri", "onscripter", "tyranoscript", "artemis"].contains(engine)
    }

    var body: some View {
        GeometryReader { proxy in
            let unit = min(CGFloat(scale), proxy.size.width / 344, proxy.size.height / 232)
            VStack {
                Spacer(minLength: 0)
                HStack(alignment: .bottom, spacing: 4) {
                    if novel {
                        HStack(spacing: 8) {
                            key("arrow.uturn.backward", 33, "controls.history", 48 * unit)
                            key("forward.fill", 17, "controls.skip", 48 * unit)
                        }
                    } else {
                        DirectionDisc(size: 148 * unit, send: send)
                    }
                    Spacer(minLength: 0)
                    VStack(alignment: .trailing, spacing: 9) {
                        if !novel {
                            HStack(spacing: 5) {
                                key("chevron.left.2", 81, "controls.prev", 44 * unit)
                                key("chevron.right.2", 87, "controls.next", 44 * unit)
                                key("figure.run", 16, "controls.dash", 44 * unit)
                            }
                        }
                        HStack(alignment: .bottom, spacing: 9) {
                            key("xmark", novel ? 27 : 88, "controls.cancel", 54 * unit)
                            key("checkmark", novel ? 13 : 90, "controls.confirm", 66 * unit)
                                .padding(.bottom, novel ? 0 : 16 * unit)
                        }
                    }
                }
                .padding(.horizontal, 14 * unit)
                .padding(.bottom, 10)
            }
        }
    }

    private func key(_ symbol: String, _ code: Int, _ label: LocalizedStringKey, _ size: CGFloat) -> some View {
        GameControlButton(symbol: symbol, label: label, size: size, primary: code == 90 || code == 13) {
            send(code, $0)
        }
    }
}

private struct DirectionDisc: View {
    let size: CGFloat
    let send: (Int, Bool) -> Void
    @State private var active: Set<Int> = []
    @GestureState private var tracking = false

    var body: some View {
        ZStack {
            Circle().fill(.black.opacity(0.6)).overlay(Circle().stroke(.white.opacity(0.32)))
            Circle().fill(.white.opacity(0.15)).frame(width: size * 0.32)
            ForEach(0..<4, id: \.self) { index in
                let angle = Double(index) * 90
                Image(systemName: "chevron.up")
                    .font(.system(size: size * 0.14, weight: .bold))
                    .foregroundStyle(active.contains([38,39,40,37][index]) ? Color.mint : Color.white)
                    .offset(y: -size * 0.34)
                    .rotationEffect(.degrees(angle))
            }
        }
        .frame(width: size, height: size)
        .contentShape(Circle())
        .gesture(DragGesture(minimumDistance: 0)
            .updating($tracking) { _, state, _ in state = true }
            .onChanged { value in
                let dx = value.location.x - size / 2
                let dy = value.location.y - size / 2
                var keys = Set<Int>()
                if hypot(dx, dy) > size * 0.105 {
                    if abs(dx) > abs(dy) * 0.42 { keys.insert(dx < 0 ? 37 : 39) }
                    if abs(dy) > abs(dx) * 0.42 { keys.insert(dy < 0 ? 38 : 40) }
                }
                update(keys)
            }
            .onEnded { _ in update([]) })
        .onChange(of: tracking) { _, value in if !value { update([]) } }
        .onDisappear { update([]) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("controls.direction")
        .accessibilityAction(named: Text("controls.up")) { tap(38) }
        .accessibilityAction(named: Text("controls.down")) { tap(40) }
        .accessibilityAction(named: Text("controls.left")) { tap(37) }
        .accessibilityAction(named: Text("controls.right")) { tap(39) }
    }

    private func tap(_ key: Int) {
        Task { @MainActor in
            send(key, true)
            try? await Task.sleep(for: .milliseconds(100))
            send(key, false)
        }
    }

    private func update(_ keys: Set<Int>) {
        guard keys != active else { return }
        for key in active.subtracting(keys) { send(key, false) }
        for key in keys.subtracting(active) { send(key, true) }
        active = keys
    }
}

private struct GameControlButton: View {
    let symbol: String
    let label: LocalizedStringKey
    let size: CGFloat
    let primary: Bool
    let send: (Bool) -> Void
    @State private var held = false
    @GestureState private var tracking = false

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.38, weight: .bold))
            .frame(width: size, height: size)
            .foregroundStyle(primary ? Color.black : Color.white)
            .background(primary ? Color.mint : Color.black.opacity(0.68), in: Circle())
            .overlay(Circle().stroke(.white.opacity(0.48)))
            .scaleEffect(held ? 0.9 : 1)
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 0)
                .updating($tracking) { _, state, _ in state = true }
                .onChanged { _ in setHeld(true) }
                .onEnded { _ in setHeld(false) })
            .onChange(of: tracking) { _, value in if !value { setHeld(false) } }
            .onDisappear { setHeld(false) }
            .accessibilityLabel(label)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { setHeld(true); setHeld(false) }
    }

    private func setHeld(_ value: Bool) {
        guard held != value else { return }
        held = value
        send(value)
    }
}

private nonisolated final class GameLocalStorageBridge: NSObject, WKScriptMessageHandler, @unchecked Sendable {
    static let messageName = "yumeStorage"

    private static let maximumKeyByteCount = 4 * 1_024
    private static let maximumValueByteCount = 8 * 1_024 * 1_024
    private static let maximumStoreByteCount = 20 * 1_024 * 1_024

    private let saveFileURL: URL
    private let queue = DispatchQueue(label: "com.yume.game-save-storage", qos: .utility)
    private var values: [String: String]

    init(saveRootURL: URL) {
        self.saveFileURL = saveRootURL.appendingPathComponent("local-storage.json")
        self.values = Self.loadValues(from: saveFileURL)
    }

    @MainActor
    func bootstrapScript() -> WKUserScript {
        let encodedValues = (try? JSONSerialization.data(withJSONObject: values, options: [.sortedKeys])) ?? Data("{}".utf8)
        let json = String(decoding: encodedValues, as: UTF8.self)
        let source = """
        (() => {
          const values = Object.assign(Object.create(null), \(json));
          const keys = () => Object.keys(values);
          const utf8Length = value => new TextEncoder().encode(value).length;
          const persist = message => {
            if (utf8Length(JSON.stringify(values)) > \(Self.maximumStoreByteCount)) {
              throw new DOMException("Storage quota exceeded", "QuotaExceededError");
            }
            window.webkit.messageHandlers.\(Self.messageName).postMessage(message);
          };
          const storage = {
            get length() { return keys().length; },
            key(index) { const key = keys()[Number(index)]; return key === undefined ? null : key; },
            getItem(key) { key = String(key); return Object.prototype.hasOwnProperty.call(values, key) ? values[key] : null; },
            setItem(key, value) {
              key = String(key); value = String(value);
              if (utf8Length(key) > \(Self.maximumKeyByteCount) ||
                  utf8Length(value) > \(Self.maximumValueByteCount)) {
                throw new DOMException("Storage quota exceeded", "QuotaExceededError");
              }
              const previous = Object.prototype.hasOwnProperty.call(values, key) ? values[key] : undefined;
              values[key] = value;
              try { persist({op: "set", key, value}); }
              catch (error) {
                if (previous === undefined) delete values[key]; else values[key] = previous;
                throw error;
              }
            },
            removeItem(key) {
              key = String(key); delete values[key];
              window.webkit.messageHandlers.\(Self.messageName).postMessage({op: "remove", key});
            },
            clear() {
              Object.keys(values).forEach(key => delete values[key]);
              window.webkit.messageHandlers.\(Self.messageName).postMessage({op: "clear"});
            }
          };
          const proxy = new Proxy(storage, {
            get(target, key) {
              if (key in target || typeof key === "symbol") return Reflect.get(target, key);
              return target.getItem(key) ?? undefined;
            },
            set(target, key, value) { target.setItem(key, value); return true; },
            deleteProperty(target, key) { target.removeItem(key); return true; },
            ownKeys() { return keys(); },
            has(target, key) { return key in target || Object.prototype.hasOwnProperty.call(values, key); },
            getOwnPropertyDescriptor(target, key) {
              if (Object.prototype.hasOwnProperty.call(values, key))
                return {value: values[key], enumerable: true, configurable: true, writable: true};
            }
          });
          Object.defineProperty(window, "localStorage", {value: proxy, configurable: false});
        })();
        """
        return WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: false)
    }

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        guard message.name == Self.messageName,
              let body = message.body as? [String: Any],
              let operation = body["op"] as? String
        else { return }

        let key = body["key"] as? String
        let value = body["value"] as? String
        queue.async { [self, operation, key, value] in
            apply(operation: operation, key: key, value: value)
        }
    }

    private func apply(operation: String, key: String?, value: String?) {
        switch operation {
        case "set":
            guard let key, let value,
                  key.utf8.count <= Self.maximumKeyByteCount,
                  value.utf8.count <= Self.maximumValueByteCount
            else { return }
            var candidate = values
            candidate[key] = value
            guard let data = try? JSONSerialization.data(withJSONObject: candidate, options: [.sortedKeys]),
                  data.count <= Self.maximumStoreByteCount
            else { return }
            values = candidate
            write(data)
        case "remove":
            guard let key else { return }
            values.removeValue(forKey: key)
            persistValues()
        case "clear":
            values.removeAll(keepingCapacity: false)
            persistValues()
        default:
            break
        }
    }

    private func persistValues() {
        guard let data = try? JSONSerialization.data(withJSONObject: values, options: [.sortedKeys]) else { return }
        write(data)
    }

    private func write(_ data: Data) {
        var options: Data.WritingOptions = [.atomic]
        #if os(iOS)
        options.insert(.completeFileProtectionUntilFirstUserAuthentication)
        #endif
        try? data.write(to: saveFileURL, options: options)
    }

    private static func loadValues(from url: URL) -> [String: String] {
        guard let data = try? Data(contentsOf: url, options: [.mappedIfSafe]),
              data.count <= maximumStoreByteCount,
              let object = try? JSONSerialization.jsonObject(with: data),
              let values = object as? [String: String]
        else { return [:] }
        return values
    }
}
