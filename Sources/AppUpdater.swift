import AppKit
import BerthCore
import BerthUI
import Observation

@MainActor
@Observable
final class AppUpdater {
    enum Status: Equatable {
        case idle, checking, downloading
        case upToDate(String)
        case ready(String)
        case blocked(String)
        case failed(String)
    }

    enum Trigger {
        case scheduled, manual
    }

    private enum AfterSwap: String {
        case open, background, quiet
    }

    nonisolated static let releasesURL = URL(string: "https://github.com/gustaferiksson/berth/releases/latest")!
    nonisolated static let requirement = "=anchor apple generic and certificate leaf[subject.OU] = \"82K3YC8HVF\" and identifier \"dev.gustaf.berth\""
    nonisolated static let currentVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    private static let checkInterval: TimeInterval = 24 * 60 * 60
    static let restartDelay: TimeInterval = 15
    private nonisolated static let stagingPrefix = ".berth-update-"
    private nonisolated static let swapFailureKey = "updateSwapFailure"

    private(set) var status = Status.idle
    private(set) var staged: (version: String, app: URL)? {
        didSet {
            idleTimer?.invalidate()
            guard staged != nil else {
                idleTimer = nil
                pendingRestart = nil
                return
            }

            // swiftlint:disable:next polling_loop - isIdle has no change event; this runs only while an update waits to install
            idleTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.relaunchIfSettled() }
            }
        }
    }

    private(set) var pendingRestart: (version: String, deadline: Date)?
    private(set) var isPostponed = false
    @ObservationIgnored private var newerVersion: String?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var wakeObserver: (any NSObjectProtocol)?
    @ObservationIgnored private var swapping = false
    @ObservationIgnored private var idleTimer: Timer?
    @ObservationIgnored var busySessions: () -> Int = { 0 }
    @ObservationIgnored var isIdle: () -> Bool = { false }

    var isBusy: Bool { status == .checking || status == .downloading }

    nonisolated static var isSelfUpdatable: Bool {
        #if DEBUG
        false
        #else
        Bundle.main.bundleURL.pathExtension == "app"
        #endif
    }

    nonisolated static var installDir: URL { Bundle.main.bundleURL.deletingLastPathComponent() }

    func start() {
        guard Self.isSelfUpdatable else {
            status = .blocked("This build doesn’t update itself.")
            return
        }

        Task { await Self.clearStaging() }
        // build.sh stamps local builds "<describe>-local", which would otherwise compare older than every release.
        guard !Self.currentVersion.hasSuffix("-local") else { return }

        if let failure = UserDefaults.standard.string(forKey: Self.swapFailureKey) {
            UserDefaults.standard.removeObject(forKey: Self.swapFailureKey)
            isPostponed = true
            status = .failed("The last update didn’t install: \(failure)")
        } else {
            check()
        }
        // swiftlint:disable:next polling_loop - one release check a day; GitHub has no push to a local app
        timer = Timer.scheduledTimer(withTimeInterval: Self.checkInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.check() }
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.check() }
        }
    }

    func check(_ trigger: Trigger = .scheduled) {
        guard Self.isSelfUpdatable else {
            status = .blocked("This build doesn’t update itself.")
            return
        }
        guard !isBusy else { return }

        let previous = status
        status = .checking
        Task { await runCheck(trigger, previous: previous) }
    }

    private func runCheck(_ trigger: Trigger, previous: Status) async {
        guard let latest = await Self.latestVersion() else {
            if let staged {
                status = .ready(staged.version)
                if trigger == .manual { offer(staged.version) }
                return
            }
            status = trigger == .manual ? .failed("Couldn’t reach github.com.") : newerVersion == nil ? .idle : previous
            return
        }
        guard Self.isNewerVersion(latest, than: Self.currentVersion) else {
            newerVersion = nil
            staged = nil
            await Self.clearStaging()
            status = .upToDate(Self.currentVersion)
            if trigger == .manual {
                let panel = NSAlert()
                panel.messageText = "You’re up to date"
                panel.informativeText = "Berth \(Self.currentVersion) is the latest version."
                panel.runModal()
            }
            return
        }

        newerVersion = latest
        if let staged, staged.version == latest, await Task.detached(operation: { assertingOffMain { FileManager.default.fileExists(atPath: staged.app.path) } }).value {
            status = .ready(latest)
            if trigger == .manual { offer(latest) }
            return
        }
        staged = nil
        await Self.clearStaging()
        guard FileManager.default.isWritableFile(atPath: Self.installDir.path) else {
            status = .blocked("Berth can’t update itself in \(Self.installDir.path). Download it instead.")
            if trigger == .manual { NSWorkspace.shared.open(Self.releasesURL) }
            return
        }

        status = .downloading
        do {
            staged = try await (latest, Self.downloadVerified(version: latest))
            status = .ready(latest)
            if trigger == .manual { offer(latest) }
        } catch {
            status = .failed(error.localizedDescription)
            if trigger == .manual { NSWorkspace.shared.open(Self.releasesURL) }
        }
    }

    private func offer(_ version: String) {
        let panel = NSAlert()
        panel.messageText = "Berth \(version) is ready"
        panel.informativeText = "When no session is working and you stop typing, Berth gives you 15 seconds to postpone, then restarts to install it. Otherwise it installs when you quit. Sessions resume after the restart."
        panel.addButton(withTitle: "Install When Idle")
        panel.addButton(withTitle: "Install and Relaunch")
        NSApp.activate()
        guard panel.runModal() == .alertSecondButtonReturn else {
            isPostponed = false
            return
        }

        installAndRelaunch()
    }

    func installAndRelaunch() {
        let busy = busySessions()
        if busy > 0 {
            let panel = NSAlert()
            panel.alertStyle = .warning
            panel.messageText = busy == 1 ? "1 session has work in progress" : "\(busy) sessions have work in progress"
            panel.informativeText = "Installing now stops \(busy == 1 ? "it" : "them"). Berth resumes \(busy == 1 ? "it" : "them") after it relaunches, but the work in progress is lost."
            panel.addButton(withTitle: "Cancel")
            panel.addButton(withTitle: "Install and Relaunch").hasDestructiveAction = true
            NSApp.activate()
            guard panel.runModal() == .alertSecondButtonReturn else { return }
        }
        relaunch(then: .open)
    }

    func postpone() {
        isPostponed = true
        pendingRestart = nil
    }

    #if DEBUG
    func showPendingRestart(version: String, deadline: Date) {
        pendingRestart = (version, deadline)
    }
    #endif

    private func relaunchIfSettled() {
        guard let staged, !swapping, !isPostponed, isIdle() else {
            if pendingRestart != nil { pendingRestart = nil }
            return
        }
        guard let pendingRestart else {
            pendingRestart = (staged.version, .now + Self.restartDelay)
            return
        }
        guard pendingRestart.deadline <= .now else { return }

        relaunch(then: NSApp.isActive ? .open : .background)
    }

    private func relaunch(then after: AfterSwap) {
        if let reason = spawnSwap(then: after) {
            if !isBusy { status = .blocked(reason) }
            postpone()
            return
        }
        NSApp.terminate(nil)
    }

    func installOnQuit() {
        guard staged != nil else { return }

        _ = spawnSwap(then: .quiet)
    }

    private func spawnSwap(then after: AfterSwap) -> String? {
        guard !swapping else { return nil }

        // swiftlint:disable:next main_thread_file_probe - single check before spawning the install swap at quit
        guard let staged, FileManager.default.fileExists(atPath: staged.app.path) else {
            staged = nil
            return "The downloaded update is missing. Check for updates again."
        }

        let installed = Self.bundleVersion(of: Bundle.main.bundleURL)
        if let installed, !Self.isNewerVersion(staged.version, than: installed) {
            self.staged = nil
            Task { await Self.clearStaging() }
            return "\(installed) is already installed."
        }
        guard FileManager.default.isWritableFile(atPath: Self.installDir.path) else {
            return "\(Self.installDir.path) isn’t writable."
        }
        guard getuid() != 0 else { return "Berth doesn’t update itself while running as root." }

        let script = URL.temporaryDirectory.appending(path: "berth-update-\(UUID().uuidString).sh")
        guard (try? Self.swapScript.write(to: script, atomically: true, encoding: .utf8)) != nil else {
            return "Couldn’t prepare the update."
        }

        // Backgrounded so it's orphaned to launchd: applicationWillTerminate hangs up every descendant.
        let launcher = Process()
        launcher.executableURL = URL(filePath: "/bin/sh")
        launcher.arguments = ["-c", "/bin/sh \"$@\" &", "sh", script.path, "\(getpid())", staged.app.path, Bundle.main.bundleURL.path, after.rawValue, installed ?? "", Bundle.main.bundleIdentifier ?? ""]
        guard (try? launcher.run()) != nil else { return "Couldn’t start the update." }

        // swiftlint:disable:next blocking_io - sh backgrounds the swap script and exits at once; it must finish before swapping is set for quit
        launcher.waitUntilExit()

        swapping = true
        return nil
    }

    private nonisolated static func latestVersion() async -> String? {
        var request = URLRequest(url: releasesURL)
        request.httpMethod = "HEAD"
        guard let (_, response) = try? await URLSession.shared.data(for: request, delegate: RedirectBlocker()),
              let location = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Location")
        else { return nil }

        return releaseVersion(fromLocation: location)
    }

    private nonisolated static func clearStaging() async {
        await Task.detached {
            let leftovers = assertingOffMain { (try? FileManager.default.contentsOfDirectory(atPath: installDir.path)) ?? [] }
            for entry in leftovers where entry.hasPrefix(stagingPrefix) {
                try? FileManager.default.removeItem(at: installDir.appending(path: entry))
            }
        }.value
    }

    @concurrent private nonisolated static func downloadVerified(version: String) async throws -> URL {
        let fileManager = FileManager.default
        let root = installDir.appending(path: "\(stagingPrefix)\(UUID().uuidString)")
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        var keep = false
        defer { if !keep { try? fileManager.removeItem(at: root) } }

        let zipURL = URL(string: "https://github.com/gustaferiksson/berth/releases/download/v\(version)/Berth-\(version).zip")!
        let (download, response) = try await URLSession.shared.download(from: zipURL)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateFailure("The update download failed.") }

        let zip = root.appending(path: "Berth.zip")
        try fileManager.moveItem(at: download, to: zip)
        guard run("/usr/bin/ditto", ["-x", "-k", zip.path, root.path]) else {
            throw UpdateFailure("Couldn’t unpack the update.")
        }

        try fileManager.removeItem(at: zip)

        let app = root.appending(path: "Berth.app")
        guard bundleVersion(of: app) == version else { throw UpdateFailure("The downloaded app isn’t version \(version).") }

        // spctl is avoided on purpose: it false-negatives on stapled builds.
        guard run("/usr/bin/codesign", ["--verify", "--strict", "-R", requirement, app.path]) else { throw UpdateFailure("The downloaded app failed signature checks.") }

        keep = true
        return app
    }

    private nonisolated static func bundleVersion(of app: URL) -> String? {
        guard let data = FileManager.default.contents(atPath: app.appending(path: "Contents/Info.plist").path),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return nil }

        return plist["CFBundleShortVersionString"] as? String
    }

    private nonisolated static func run(_ tool: String, _ arguments: [String]) -> Bool {
        let process = Process()
        process.executableURL = URL(filePath: tool)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return false }

        assertingOffMain { process.waitUntilExit() }
        return process.terminationStatus == 0
    }

    private nonisolated static func releaseVersion(fromLocation location: String) -> String? {
        guard let tag = location.split(separator: "/").last else { return nil }

        let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : String(tag)
        guard !version.isEmpty, version.allSatisfy({ ($0.isASCII && $0.isNumber) || $0 == "." }) else { return nil }

        return version
    }

    private nonisolated static func isNewerVersion(_ remote: String, than local: String) -> Bool {
        let components = { (version: String) in
            (version.hasPrefix("v") ? String(version.dropFirst()) : version).split(separator: ".").map { Int($0) ?? 0 }
        }
        let remoteParts = components(remote)
        let localParts = components(local)
        for index in 0..<max(remoteParts.count, localParts.count) {
            let remotePart = index < remoteParts.count ? remoteParts[index] : 0
            let localPart = index < localParts.count ? localParts[index] : 0
            if remotePart != localPart { return remotePart > localPart }
        }
        return false
    }

    // Paths only ever arrive as arguments; interpolating one into this script would make it shell-injectable.
    private nonisolated static let swapScript = """
    #!/bin/sh
    set -u
    trap '' HUP TERM
    [ "$(id -u)" = "0" ] && exit 1
    pid=$1; staged=$2; target=$3; relaunch=$4; expected=$5; domain=$6
    reopen() {
      if [ "$relaunch" = "open" ]; then open "$target"; elif [ "$relaunch" = "background" ]; then open -g "$target"; fi
    }
    fail() {
      /usr/bin/defaults write "$domain" \(swapFailureKey) "$1"
      kill -0 "$pid" 2>/dev/null || reopen
      exit 1
    }
    i=0
    while kill -0 "$pid" 2>/dev/null && [ "$i" -lt 300 ]; do sleep 0.2; i=$((i+1)); done
    kill -0 "$pid" 2>/dev/null && fail "Berth didn’t quit within a minute."
    [ -d "$staged" ] && [ -d "$target" ] || fail "The update or the installed app went missing."
    now=$(/usr/bin/plutil -extract CFBundleShortVersionString raw -o - "$target/Contents/Info.plist" 2>/dev/null)
    [ "$now" = "$expected" ] || fail "The installed app changed to version ${now:-unknown}."
    backup="$target.berth-old"
    rm -rf "$backup"
    mv "$target" "$backup" || fail "Couldn’t move the installed app aside."
    if ! mv "$staged" "$target"; then
      mv "$backup" "$target" || target=$backup
      fail "Couldn’t move the update into place."
    fi
    rm -rf "$backup"
    rm -rf "$(dirname "$staged")"
    reopen
    rm -f "$0"
    exit 0
    """
}

private nonisolated struct UpdateFailure: LocalizedError {
    let errorDescription: String?

    init(_ message: String) {
        errorDescription = message
    }
}

// URLSession follows redirects by default, and the release tag lives only in the 302's Location header.
private final nonisolated class RedirectBlocker: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_: URLSession, task _: URLSessionTask, willPerformHTTPRedirection _: HTTPURLResponse, newRequest _: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
