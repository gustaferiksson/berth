import AppKit
import BerthCore
import BerthUI
import Observation
import WebKit

struct BrowserExtensionSource: Codable, Equatable {
    enum Kind: String, Codable {
        case folder, zip, safari
    }

    let kind: Kind
    let path: String

    var url: URL { URL(filePath: path) }

    init(url: URL, kind: Kind? = nil) {
        path = url.standardizedFileURL.path
        self.kind = kind ?? (["zip": .zip, "appex": .safari][url.pathExtension.lowercased()] ?? .folder)
    }

    func load(staging directory: URL) async throws -> WKWebExtension {
        if kind == .safari {
            guard let bundle = Bundle(url: url) else {
                throw BrowserExtensionError("The Safari extension bundle could not be opened.")
            }

            return try await WKWebExtension(appExtensionBundle: bundle)
        }
        let source = url
        let staged = try await Task.detached { try BrowserExtensionShims.stage(source, into: directory) }.value
        return try await WKWebExtension(resourceBaseURL: staged)
    }
}

struct BrowserExtensionEntry: Codable, Identifiable {
    let id: UUID
    var name: String
    let source: BrowserExtensionSource
    var isEnabled: Bool
    var isPinned: Bool?
    var chromeID: String?
}

struct BrowserExtensionError: LocalizedError {
    let message: String
    var errorDescription: String? { message }

    init(_ message: String) {
        self.message = message
    }
}

@MainActor
@Observable
final class BrowserExtensions: NSObject {
    static let enabledKey = "browserExtensionsEnabled"
    static let entriesKey = "browserExtensions"
    private static let storageID = UUID(uuidString: "E07B275D-6D70-4DD8-A5B1-D8EC57FF9805")!

    private(set) var entries: [BrowserExtensionEntry]
    private(set) var errors: [UUID: String] = [:]
    private(set) var contexts: [UUID: WKWebExtensionContext] = [:]
    private(set) var actionRevision = 0
    private(set) var isEnabled = false
    let controller: WKWebExtensionController
    @ObservationIgnored weak var browser: BrowserModel?
    @ObservationIgnored private var loads: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var errorObservers: [UUID: any NSObjectProtocol] = [:]
    @ObservationIgnored var windows: [String: BrowserExtensionWindow] = [:]
    @ObservationIgnored var focusedKey: String?
    @ObservationIgnored weak var announcedFocus: BrowserExtensionWindow?
    @ObservationIgnored var tabPositions: [BrowserTab: BrowserExtensionTabPosition] = [:]
    @ObservationIgnored var activeTabs: [String: BrowserTab] = [:]
    @ObservationIgnored var grants: [String: BrowserExtensionGrants]
    @ObservationIgnored var grantObservers: [UUID: [any NSObjectProtocol]] = [:]
    @ObservationIgnored weak var popupAnchor: NSView?
    @ObservationIgnored var popup: NSPopover?
    @ObservationIgnored var grantsForSnapshot = false
    @ObservationIgnored var ports: [ObjectIdentifier: (port: WKWebExtension.MessagePort, host: NativeMessagingHost)] = [:]
    @ObservationIgnored var nativeHostDirectories: [URL] = []

    var persists: Bool { browser?.persistsExtensions == true }

    init(browser: BrowserModel, websiteDataStore: WKWebsiteDataStore, rules: WKContentRuleList?) {
        self.browser = browser
        let persistent = browser.persistsExtensions
        let defaults = UserDefaults.standard
        entries = persistent ? Self.read([BrowserExtensionEntry].self, key: Self.entriesKey) ?? [] : []
        grants = persistent ? Self.read([String: BrowserExtensionGrants].self, key: BrowserExtensionGrants.storageKey) ?? [:] : [:]

        let configuration: WKWebExtensionController.Configuration = persistent ? .init(identifier: Self.storageID) : .nonPersistent()
        if persistent {
            let bundleID = Bundle.main.bundleIdentifier ?? "dev.gustaf.berth"
            let directory = URL.applicationSupportDirectory.appending(path: bundleID).appending(path: "extensions")
            let setter = NSSelectorFromString("_setStorageDirectoryPath:")
            if configuration.responds(to: setter) { configuration.perform(setter, with: directory.path) }
        }
        configuration.defaultWebsiteDataStore = websiteDataStore
        let webViewConfiguration = WKWebViewConfiguration()
        webViewConfiguration.websiteDataStore = websiteDataStore
        if let rules { webViewConfiguration.userContentController.add(rules) }
        if let script = BrowserExtensionShims.script {
            webViewConfiguration.userContentController.addUserScript(WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        }
        configuration.webViewConfiguration = webViewConfiguration
        try? FileManager.default.removeItem(at: BrowserExtensionShims.stagingRoot)
        controller = WKWebExtensionController(configuration: configuration)
        super.init()
        controller.delegate = self
        setEnabled(persistent && defaults.bool(forKey: Self.enabledKey))
    }

    override nonisolated func responds(to selector: Selector?) -> Bool {
        let native = [
            "webExtensionController:sendMessage:toApplicationWithIdentifier:forExtensionContext:replyHandler:",
            "webExtensionController:connectUsingMessagePort:forExtensionContext:completionHandler:",
        ]
        guard let selector, native.contains(NSStringFromSelector(selector)) else { return super.responds(to: selector) }

        return MainActor.assumeIsolated { entries.contains { $0.source.kind != .safari && contexts[$0.id] != nil } }
    }

    func safariExtensionNativeMessagingError(for context: WKWebExtensionContext) -> BrowserExtensionError? {
        guard let entry = entries.first(where: { $0.id.uuidString == context.uniqueIdentifier }), entry.source.kind == .safari else { return nil }

        let error = BrowserExtensionError("macOS only lets Safari reach this extension's app, so it cannot talk to its desktop app from Berth.")
        errors[entry.id] = error.message
        return error
    }

    func setNativeError(_ message: String, contextID: String) {
        guard let id = UUID(uuidString: contextID) else { return }

        errors[id] = message
    }

    func nativeHostClosed(_ name: String?, status: Int32, stderr: String, contextID: String) {
        #if DEBUG
        print("extension native exit \(name ?? "") status \(status) stderr \(stderr.isEmpty ? "none" : String(stderr.prefix(200)))")
        #endif
        let said = stderr.isEmpty ? "" : " It said \(stderr.prefix(200))."
        let hint = name?.contains("1password") == true ? " Add Berth in 1Password under Settings, Browser, Add Browser (Berth must be in Applications), then restart Berth." : ""
        setNativeError("The native messaging host \(name ?? "") closed the connection (exit status \(status)).\(said)\(hint)", contextID: contextID)
    }

    func chromeID(for context: WKWebExtensionContext) -> String? {
        entries.first { $0.id.uuidString == context.uniqueIdentifier }?.chromeID
    }

    func setEnabled(_ enabled: Bool) {
        guard isEnabled != enabled else { return }

        isEnabled = enabled
        if enabled {
            for entry in entries where entry.isEnabled { scheduleLoad(entry) }
        } else {
            for entry in entries { unload(entry.id) }
        }
    }

    private static var packageDirectory: URL {
        URL.applicationSupportDirectory.appending(path: Bundle.main.bundleIdentifier ?? "dev.gustaf.berth").appending(path: "extension-packages")
    }

    @discardableResult
    func add(contentsOf url: URL) async throws -> UUID {
        guard url.pathExtension.lowercased() == "crx" else {
            let manifest = await Task.detached { try? Data(contentsOf: url.appending(path: "manifest.json")) }.value
            let key = (manifest.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any])?["key"] as? String
            return add(BrowserExtensionSource(url: url), chromeID: key.flatMap(ChromeExtension.id(forManifestKey:)))
        }

        let crx = try await Task.detached { try Data(contentsOf: url) }.value
        let package = try ChromeExtension.package(crx: crx)
        try FileManager.default.createDirectory(at: Self.packageDirectory, withIntermediateDirectories: true)
        let archive = Self.packageDirectory.appending(path: "\(package.id).zip")
        try package.archive.write(to: archive)
        return add(BrowserExtensionSource(url: archive), name: url.deletingPathExtension().lastPathComponent, chromeID: package.id)
    }

    @discardableResult
    func add(_ source: BrowserExtensionSource, name: String? = nil, chromeID: String? = nil) -> UUID {
        if let installed = entries.first(where: { $0.source == source }) {
            setEnabled(true, for: installed.id)
            return installed.id
        }

        let entry = BrowserExtensionEntry(id: UUID(), name: name ?? source.url.deletingPathExtension().lastPathComponent, source: source, isEnabled: true, chromeID: chromeID)
        entries.append(entry)
        saveEntries()
        if isEnabled { scheduleLoad(entry) }
        return entry.id
    }

    func setEnabled(_ enabled: Bool, for id: UUID) {
        guard let index = entries.firstIndex(where: { $0.id == id }), entries[index].isEnabled != enabled else { return }

        entries[index].isEnabled = enabled
        saveEntries()
        if enabled, isEnabled { scheduleLoad(entries[index]) }
        if !enabled { unload(id) }
    }

    func setPinned(_ pinned: Bool, for id: UUID) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }

        entries[index].isPinned = pinned
        saveEntries()
    }

    func perform(_ entry: BrowserExtensionEntry, for tab: BrowserTab?, anchoredTo anchor: NSView?) {
        guard let context = contexts[entry.id] else { return }

        performAction(context, for: tab, anchoredTo: anchor)
    }

    func remove(_ id: UUID) {
        unload(id)
        if let source = entries.first(where: { $0.id == id })?.source, source.url.deletingLastPathComponent() == Self.packageDirectory {
            try? FileManager.default.removeItem(at: source.url)
        }
        entries.removeAll { $0.id == id }
        errors[id] = nil
        grants[id.uuidString] = nil
        saveEntries()
        saveGrants()
    }

    func actions(for tab: BrowserTab?) -> [(entry: BrowserExtensionEntry, action: WKWebExtension.Action)] {
        _ = actionRevision
        return entries.compactMap { entry in
            contexts[entry.id]?.action(for: tab).map { (entry, $0) }
        }
    }

    private func scheduleLoad(_ entry: BrowserExtensionEntry) {
        guard loads[entry.id] == nil, contexts[entry.id] == nil else { return }

        errors[entry.id] = nil
        loads[entry.id] = Task { [weak self] in
            do {
                let webExtension = try await entry.source.load(staging: BrowserExtensionShims.stagingRoot.appending(path: entry.id.uuidString))
                if !Task.isCancelled { try self?.load(webExtension, for: entry.id) }
            } catch {
                if !Task.isCancelled { self?.errors[entry.id] = error.localizedDescription }
            }
            if !Task.isCancelled { self?.loads[entry.id] = nil }
        }
    }

    private func load(_ webExtension: WKWebExtension, for id: UUID) throws {
        let context = WKWebExtensionContext(for: webExtension)
        context.uniqueIdentifier = id.uuidString
        context.baseURL = URL(string: "webkit-extension://\(id.uuidString.lowercased())/")!
        context.hasAccessToPrivateData = true
        applyGrants(to: context)
        guard !Task.isCancelled else { return }

        if let browser { updateWindows(in: browser) }

        try controller.load(context)
        contexts[id] = context
        if let index = entries.firstIndex(where: { $0.id == id }), let name = webExtension.displayName, entries[index].name != name {
            entries[index].name = name
            saveEntries()
        }
        observe(context, id: id)
    }

    func waitForLoads() async {
        for task in Array(loads.values) { await task.value }
    }

    private func unload(_ id: UUID) {
        loads.removeValue(forKey: id)?.cancel()
        defer { try? FileManager.default.removeItem(at: BrowserExtensionShims.stagingRoot.appending(path: id.uuidString)) }
        guard let context = contexts[id] else { return }

        do {
            try controller.unload(context)
            contexts[id] = nil
            if let observer = errorObservers.removeValue(forKey: id) { NotificationCenter.default.removeObserver(observer) }
            for observer in grantObservers.removeValue(forKey: id) ?? [] { NotificationCenter.default.removeObserver(observer) }
        } catch {
            errors[id] = error.localizedDescription
        }
    }

    private func observe(_ context: WKWebExtensionContext, id: UUID) {
        refreshErrors(of: context, id: id)
        errorObservers[id] = NotificationCenter.default.addObserver(forName: WKWebExtensionContext.errorsDidUpdateNotification, object: context, queue: .main) { [weak self, weak context] _ in
            MainActor.assumeIsolated {
                if let self, let context { self.refreshErrors(of: context, id: id) }
            }
        }
        observeGrants(for: context, id: id)
    }

    private func refreshErrors(of context: WKWebExtensionContext, id: UUID) {
        let messages = (context.webExtension.errors + context.errors).map(\.localizedDescription)
        errors[id] = messages.isEmpty ? nil : messages.joined(separator: "\n")
    }

    private func saveEntries() {
        if persists { UserDefaults.standard.set(try? JSONEncoder().encode(entries), forKey: Self.entriesKey) }
    }

    private static func read<Value: Decodable>(_ type: Value.Type, key: String) -> Value? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    func webExtensionController(_: WKWebExtensionController, didUpdate _: WKWebExtension.Action, forExtensionContext _: WKWebExtensionContext) {
        actionRevision += 1
    }
}
