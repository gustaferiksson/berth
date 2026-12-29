import AppKit
import BerthCore
import GhosttyTerminal

/// A tab's end of a terminal that runs on another Mac.
@Observable
final class RemoteSurface {
    private(set) var id: String
    let connection: MachineConnection
    var title: String?
    private(set) var problem: String?
    private(set) var copying: String?
    @ObservationIgnored var onExit: () -> Void = {}
    @ObservationIgnored weak var terminal: TerminalViewState?
    @ObservationIgnored var tabID: UUID?
    @ObservationIgnored private var window: (cols: UInt16, rows: UInt16)?
    @ObservationIgnored private var isWanted = false
    @ObservationIgnored private var hasAsked = false
    @ObservationIgnored private var isOpen = false
    @ObservationIgnored private var unsent: [Data] = []
    @ObservationIgnored private var start: RemoteTerminalStart?
    @ObservationIgnored private(set) lazy var session = InMemoryTerminalSession(
        write: { [weak self] data in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.write(data) } }
        },
        resize: { [weak self] viewport in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.resize(cols: viewport.columns, rows: viewport.rows) } }
        },
        suppressesPixelOnlyResizes: true
    )

    init(id: String, title: String? = nil, starting start: RemoteTerminalStart? = nil, connection: MachineConnection) {
        self.id = id
        self.title = title
        self.start = start
        self.connection = connection
        connection.add(self)
        reopen()
    }

    func show() {
        guard !isWanted else { return }

        isWanted = true
        reopen()
    }

    func reopen() {
        hasAsked = false
        isOpen = false
        problem = nil
        guard connection.isReady else { return }

        // The session in a tab changes on /clear, the tab doesn't.
        if let tab = tabID?.uuidString, tab != id {
            connection.remove(self)
            id = tab
            connection.add(self)
        }
        // Repeating it is safe: the other Mac starts each id once.
        if let start { connection.send(.terminalStart(start)) }
        guard isWanted, let window else { return }

        hasAsked = true
        connection.send(.terminalOpen(id: id, cols: window.cols, rows: window.rows))
    }

    func close(endsTab: Bool) {
        if endsTab { connection.end(self) } else { connection.send(.terminalClose(id: id, endsTab: false)) }
        connection.remove(self)
    }

    func receive(_ data: Data) {
        session.receive(data)
        start = nil
        guard !isOpen else { return }

        // The other Mac may still be starting the session. Its first output shows that it takes input.
        isOpen = true
        let waiting = unsent
        unsent = []
        for data in waiting { write(data) }
    }

    func ended(_ reason: String?) {
        hasAsked = false
        isOpen = false
        unsent = []
        problem = reason
        if reason == nil { onExit() }
    }

    func write(_ data: Data) {
        guard connection.state == .connected else { return }
        guard isOpen else {
            unsent.append(data)
            return show()
        }

        for start in stride(from: 0, to: data.count, by: RemoteLibrary.maxInputBytes) {
            connection.send(.terminalInput(id: id, data: data.dropFirst(start).prefix(RemoteLibrary.maxInputBytes)))
        }
    }

    /// False when the pasteboard holds no file or image, so its text is pasted as usual.
    func pasteFiles(from pasteboard: NSPasteboard, prefersImage: Bool = false) -> Bool {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        guard urls.isEmpty else {
            Task { await paste(urls) }
            return true
        }
        guard prefersImage || pasteboard.string(forType: .string) == nil, let type = pasteboard.availableType(from: [.png, .tiff]), let data = pasteboard.data(forType: type) else { return false }

        Task {
            let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
            let file = folder.appending(path: "Pasted Image.png")
            let isSaved = await Task.detached {
                guard let png = type == .png ? data : NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:]) else { return false }

                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                return (try? png.write(to: file)) != nil
            }.value
            if isSaved { await paste([file]) }
            try? FileManager.default.removeItem(at: folder)
        }
        return true
    }

    func paste(_ files: [URL]) async {
        var paths: [String] = []
        for file in files {
            copying = file.lastPathComponent
            do {
                try await paths.append(connection.upload(file))
            } catch {
                NSSound.beep()
                copying = (error as? MachineConnection.UploadFailure)?.message ?? "\(file.lastPathComponent) could not be read."
                try? await Task.sleep(for: .seconds(4))
            }
        }
        copying = nil
        guard !paths.isEmpty else { return }

        terminal?.paste(text: paths.map { $0.contains(" ") ? "'\($0)'" : $0 }.joined(separator: " ") + " ")
    }

    private func resize(cols: UInt16, rows: UInt16) {
        guard cols > 0, rows > 0 else { return }

        window = (cols, rows)
        if hasAsked { connection.send(.terminalResize(id: id, cols: cols, rows: rows)) } else if problem == nil { reopen() }
    }
}
