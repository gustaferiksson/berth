import BerthCore
import CoreImage.CIFilterBuiltins
import Darwin
import Foundation
import Observation

enum BerthServer {
    nonisolated static let isThisProcess = CommandLine.arguments.dropFirst().first == "server"

    private static let usage = """
    usage: berth-server setup [--push-key AuthKey_XXXXXXXXXX.p8]
           berth-server status
           berth-server run
    """
    private static var quitSources: [any DispatchSourceProtocol] = []

    static func main() -> Never {
        let arguments = Array(CommandLine.arguments.dropFirst(2))
        guard ProcessInfo.processInfo.environment["BERTH_TAB_ID"] == nil else { fail("berth-server runs the sessions on this Mac, so it can’t be used from inside one.") }

        switch (arguments.first, arguments.count) {
        case ("run", _):
            run()

        case ("status", 1):
            finish { await showStatus() }

        case ("setup", 1):
            finish { await setUp() }

        case ("setup", 3) where arguments[1] == "--push-key":
            storePushKey(URL(filePath: arguments[2]))
            finish { await setUp() }

        default:
            fail(usage)
        }
        RunLoop.main.run()
        exit(0)
    }

    static func lock(_ operation: Int32) -> Bool {
        let directory = URL.applicationSupportDirectory.appending(path: Bundle.main.bundleIdentifier ?? "dev.gustaf.berth")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let descriptor = open(directory.appending(path: "running.lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { return true }

        return flock(descriptor, operation) == 0
    }

    private static func run() {
        setvbuf(stdout, nil, _IOLBF, 0)
        guard UserDefaults.standard.string(forKey: RemoteServer.tokenKey)?.isEmpty == false else { fail("Run berth-server setup first.") }

        if !lock(LOCK_EX | LOCK_NB) {
            print("Berth is already running on this Mac. Waiting for it to quit.")
            _ = lock(LOCK_EX)
        }
        for key in ProcessInfo.processInfo.environment.keys where key == "CLAUDECODE" || key.hasPrefix("CLAUDE_CODE_") { unsetenv(key) }
        let settings: [String: Any] = [RemoteServer.enabledKey: true, RemoteTerminals.enabledKey: true, GeneralSettings.conversationKey: false, GeneralSettings.reviewKey: false, GeneralSettings.localProjectsKey: true]
        UserDefaults.standard.setVolatileDomain(UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain).merging(settings) { $1 }, forName: UserDefaults.argumentDomain)
        let agents = [Agent.codex: Store.codexDirectory, .antigravity: Store.antigravityDirectory]
        // swiftlint:disable:next main_thread_file_probe - two checks at launch in a process that draws nothing
        UserDefaults.standard.register(defaults: Dictionary(uniqueKeysWithValues: agents.map { ("\($0.rawValue)Enabled", FileManager.default.fileExists(atPath: $1.path)) }))

        let store = Store.shared
        store.isAppActive = false
        store.control.update()
        store.start(restoringTabs: true)
        store.remote.update()
        quitWhenListeningFails(store.remote)
        for number in [SIGTERM, SIGINT] { signal(number, SIG_IGN) }
        quitSources = [SIGTERM, SIGINT].map { DispatchSource.makeSignalSource(signal: $0, queue: .main) }
        // brew upgrade deletes this version, and launchd then starts the new one
        let executable = open(Bundle.main.executablePath ?? "", O_EVTONLY | O_CLOEXEC)
        if executable >= 0 { quitSources.append(DispatchSource.makeFileSystemObjectSource(fileDescriptor: executable, eventMask: .delete, queue: .main)) }
        for source in quitSources {
            source.setEventHandler { MainActor.assumeIsolated { quit(store) } }
            source.resume()
        }
        print("Berth \(version) listens on 127.0.0.1:\(RemoteServer.port)")
    }

    private static func quit(_ store: Store) {
        guard !store.isTerminating else { return }

        store.isTerminating = true
        finish {
            for _ in 0..<60 where !store.control.submittingWakes.isEmpty { try? await Task.sleep(for: .milliseconds(50)) }
            store.prepareToQuit()
        }
    }

    private static func quitWhenListeningFails(_ remote: RemoteServer) {
        if let failure = remote.failure { fail(failure) }

        withObservationTracking { _ = remote.failure } onChange: {
            Task { @MainActor in quitWhenListeningFails(remote) }
        }
    }

    private static func showStatus() async {
        print("Berth \(version) is \(lock(LOCK_SH | LOCK_NB) ? "not running" : "running")")
        switch await TailscaleDetection.detect(port: RemoteServer.port) {
        case let .address(address): print("Reachable at \(address)")
        case .notServing: print("Tailscale isn’t serving it. Run berth-server setup.")
        case .notInstalled: print("Tailscale isn’t installed.")
        }
        warnWithoutDesktopLogin()
        print(UserDefaults.standard.string(forKey: RemotePush.keyIDKey)?.isEmpty == false ? "Notifications are on" : "Notifications are off. Turn them on with berth-server setup --push-key.")
    }

    private static func storePushKey(_ file: URL) {
        guard FileManager.default.isReadableFile(atPath: file.path), let id = RemotePush.keyID(of: file) else { fail("\(file.path) isn’t a readable AuthKey_XXXXXXXXXX.p8 file.") }
        guard let team = CodeSigningTeam.current else { fail("This build isn’t signed by a team, so it can’t send notifications.") }

        UserDefaults.standard.set(file.path, forKey: RemotePush.keyPathKey)
        UserDefaults.standard.set(id, forKey: RemotePush.keyIDKey)
        UserDefaults.standard.set(team, forKey: RemotePush.teamIDKey)
    }

    private static func setUp() async {
        if await TailscaleDetection.detect(port: RemoteServer.port) == .notServing {
            print("Making Berth reachable for your own devices on Tailscale")
            if let failure = await TailscaleDetection.serve(port: RemoteServer.port) { fail(failure) }
        }
        guard case let .address(address) = await TailscaleDetection.detect(port: RemoteServer.port) else { fail("Install Tailscale and sign in, then run berth-server setup again.") }

        let stored = UserDefaults.standard.string(forKey: RemoteServer.tokenKey) ?? ""
        let token = stored.isEmpty ? RemoteServer.makeToken() : stored
        UserDefaults.standard.set(token, forKey: RemoteServer.tokenKey)
        UserDefaults.standard.synchronize()
        guard case let .success(link) = RemotePairing.payload(address: address, token: token), let code = qrCode(link) else { fail("Couldn’t make a pairing code for \(address).") }

        await startService()
        print("""

        \(code)

        iPhone: scan the code with Berth Remote.
        Another Mac: paste this link in Berth’s Settings, under Remote, with Add Mac.

        \(link)

        Anyone with the code or the link can control this Mac.
        """)
        warnWithoutDesktopLogin()
    }

    // macOS unlocks the login keychain, where Claude keeps its login, at the desktop login
    private static func warnWithoutDesktopLogin() {
        var console = stat()
        guard stat("/dev/console", &console) != 0 || console.st_uid != getuid() else { return }

        print("You aren’t logged in to this Mac’s desktop, so berth-server won’t start at boot and Claude can’t read its login. Turn on automatic login in System Settings, under Users & Groups, and restart.")
    }

    private static func startService() async {
        let executable = Bundle.main.executableURL?.resolvingSymlinksInPath().path ?? ""
        guard let cellar = executable.firstRange(of: "/Cellar/berth-server/") else { return print("Start it with “\(executable) server run”.") }

        let process = Process()
        process.executableURL = URL(filePath: executable[..<cellar.lowerBound] + "/bin/brew")
        process.arguments = ["services", "restart", "berth-server"]
        let hasStarted = await Task.detached {
            guard (try? process.run()) != nil else { return false }

            assertingOffMain { process.waitUntilExit() }
            return process.terminationStatus == 0
        }.value
        guard hasStarted else { fail("Homebrew couldn’t start the service. Try “brew services restart berth-server”.") }
    }

    private static func qrCode(_ text: String) -> String? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "L"
        guard let image = filter.outputImage, let gray = CGColorSpace(name: CGColorSpace.genericGrayGamma2_2) else { return nil }

        let size = Int(image.extent.width)
        var pixels = [UInt8](repeating: 255, count: size * size)
        CIContext(options: [.useSoftwareRenderer: true]).render(image, toBitmap: &pixels, rowBytes: size, bounds: image.extent, format: .L8, colorSpace: gray)
        let quietZone = 2
        let columns = -quietZone..<size + quietZone
        return stride(from: columns.lowerBound, to: columns.upperBound, by: 2).map { row in
            let blocks = columns.map { column in
                let isDark = [row, row + 1].map { (0..<size).contains($0) && (0..<size).contains(column) && pixels[$0 * size + column] < 128 }
                return isDark[0] ? (isDark[1] ? "█" : "▀") : (isDark[1] ? "▄" : " ")
            }
            return "\u{1B}[30;107m\(blocks.joined())\u{1B}[0m"
        }.joined(separator: "\n")
    }

    private static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    private static func finish(_ work: @escaping () async -> Void) {
        Task {
            await work()
            exit(0)
        }
    }

    private static func fail(_ message: String) -> Never {
        fputs(message + "\n", stderr)
        exit(1)
    }
}
