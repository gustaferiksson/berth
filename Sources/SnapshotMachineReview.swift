#if DEBUG
import AppKit
import BerthCore
import GhosttyTerminal

extension Snapshot {
    static let machineReview = UserDefaults.standard.string(forKey: "snapshotMachineReview")

    private static let machineReviewScript = """
    set -e
    [ -d "$1/code" ] && exit 0
    mkdir -p "$1/code/ledger/src" "$1/code/web" "$1/notes" "$1/origin"
    cd "$1/code/ledger" && git init -q -b main
    printf '# Ledger\\n' > README.md
    printf 'build/\\n' > .gitignore
    printf 'let a = 1\\nlet b = 2\\nlet c = 3\\n' > src/app.swift
    cp "$2" icon.png
    git add . && git commit -q -m init
    git init -q --bare -b main "$1/origin/ledger.git"
    git config "url.$1/origin/ledger.git.insteadOf" https://github.com/acme/ledger.git
    git remote add origin https://github.com/acme/ledger.git
    git push -q -u origin main
    git checkout -q -b fix-totals
    printf 'let total = 1\\n' > src/fix.swift
    git add . && git commit -q -m "Fix the totals"
    git push -q origin fix-totals fix-totals:refs/pull/7/head
    git checkout -q main && git branch -q -D fix-totals
    git checkout -q -b totals
    printf 'let total = 0\\n' > src/totals.swift
    git add . && git commit -q -m "Add totals"
    git worktree add -q -b spare "$1/code/ledger.worktrees/spare"
    printf 'spare\\n' > "$1/code/ledger.worktrees/spare/spare.txt"
    printf 'let a = 1\\nlet b = 20\\nlet c = 3\\n' > src/app.swift
    printf '# Notes\\n\\n![icon](icon.png)\\n' > notes.md
    mkdir build && printf 'out\\n' > build/out.txt
    cd "$1/code/web" && git init -q -b main
    printf '<p>one</p>\\n' > index.html
    git add . && git commit -q -m init
    printf '<p>two</p>\\n' > index.html
    printf 'plan\\n' > "$1/notes/plan.md"
    head -c 20000000 /dev/urandom > "$1/code/ledger/build/large.png"
    """

    static func makeMachineReviewFixture(_ store: Store) async {
        let home = NSHomeDirectory()
        runScript(machineReviewScript, home, Bundle.main.bundlePath + "/Contents/Resources/AppIcon.icns")
        let ledger = home + "/code/ledger"
        let folder = home + "/.claude/projects/" + ledger.replacing(/[^A-Za-z0-9]/, with: "-")
        let id = "7a1f0c52-3a57-4a0e-9f0e-2f3f6a1b9c10"
        let edits = [home + "/code/web/index.html", home + "/notes/plan.md"].map { #"{"type":"assistant","uuid":"\#(UUID().uuidString)","isSidechain":false,"sessionId":"\#(id)","cwd":"\#(ledger)","timestamp":"\#(Date.now.ISO8601Format())","message":{"role":"assistant","content":[{"type":"tool_use","id":"t","name":"Edit","input":{"file_path":"\#($0)"}}]}}"# }
        let prompt = #"{"type":"user","uuid":"prompt","isSidechain":false,"sessionId":"\#(id)","cwd":"\#(ledger)","gitBranch":"totals","timestamp":"\#(Date.now.ISO8601Format())","message":{"role":"user","content":"Add totals to the ledger"}}"#
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        try? Data(([prompt] + edits).joined(separator: "\n").appending("\n").utf8).write(to: URL(filePath: folder + "/\(id).jsonl"))
        store.refresh()
        await store.waitForScan()
    }

    /// Both ends run on this Mac, so what the other Mac did is checked on its disk.
    static func checkMachineReview(store: Store, connection: MachineConnection, window: NSWindow, output: URL, check: (_ label: String, _ condition: () -> Bool) async -> Void) async {
        let save = { (name: String) in
            guard let image = image(of: window), let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return }

            try? png.write(to: output.deletingPathExtension().appendingPathExtension(name + ".png"))
        }
        store.showReviewPane(.changes)
        guard machineReview != "old" else {
            await check("asks for an update on an older Berth") { store.primaryReviewModel?.error?.localizedDescription.hasPrefix("Update Berth on Mac mini") == true }
            store.showReviewPane(.files)
            await check("asks for it in Files") { store.sessionTab.map { store.filesModel(for: $0).failure?.hasPrefix("Update Berth") == true } == true }
            try? await Task.sleep(for: .seconds(3))
            await check("stays connected to an older Berth") { connection.isReady }
            return
        }

        await check("reads the changes") { store.primaryReviewModel?.changes?.uncommitted.map(\.path).sorted() == ["notes.md", "src/app.swift"] && store.primaryReviewModel?.changes?.committed.map(\.path) == ["src/totals.swift"] }
        guard let model = store.primaryReviewModel, let changes = model.changes, let session = store.sessionTab, let sessionID = session.sessionID else { fail("machine review has no model") }

        let ledger = MachinePath.unwrapped(changes.root)
        let read = { (path: String) in try? String(contentsOfFile: ledger + "/" + path, encoding: .utf8) }
        let write = { (text: String, path: String) in _ = try? Data(text.utf8).write(to: URL(filePath: ledger + "/" + path)) }
        await check("counts an untracked file’s lines") { changes.uncommitted.first { $0.path == "notes.md" }?.additions == 3 }
        await check("reads the branch status") { model.status?.ahead == 1 && model.status?.commits.map(\.subject) == ["Add totals"] }

        let document = ReviewDocument(path: "src/app.swift", compare: .uncommitted)
        model.open(document)
        await check("shows a diff") { model.contents[document]?.original == .text("let a = 1\nlet b = 2\nlet c = 3\n") && model.contents[document]?.modified == .text("let a = 1\nlet b = 20\nlet c = 3\n") }
        let blame = await model.loadBlame(for: document)
        let local = await ReviewGit.blame("src/app.swift", at: changes.head, text: "let a = 1\nlet b = 20\nlet c = 3\n", in: ledger)
        await check("blames it") { blame != nil && blame?.lineCount == local?.lineCount && blame?.entries.mapValues(\.hash) == local?.entries.mapValues(\.hash) && blame?.repository == "acme/ledger" }
        try? await Task.sleep(for: .seconds(1))
        save("changes")

        model.drafts["src/app.swift"] = "let a = 1\nlet b = 30\nlet c = 3\n"
        model.save("let a = 1\nlet b = 30\nlet c = 3\n", to: "src/app.swift")
        await check("saves an edit") { read("src/app.swift")?.contains("b = 30") == true && model.drafts["src/app.swift"] == nil }
        write("let a = 1\nlet b = 40\nlet c = 3\n", "src/app.swift")
        model.drafts["src/app.swift"] = "let a = 1\nlet b = 50\nlet c = 3\n"
        model.save("let a = 1\nlet b = 50\nlet c = 3\n", to: "src/app.swift")
        await check("refuses to overwrite a change made there") { model.hasDiskConflict("src/app.swift") && model.notice?.contains("changed on disk") == true && read("src/app.swift")?.contains("b = 40") == true }
        model.notice = nil
        model.keepMine("src/app.swift")
        model.save("let a = 1\nlet b = 50\nlet c = 3\n", to: "src/app.swift")
        await check("saves after Keep Mine") { read("src/app.swift")?.contains("b = 50") == true && model.drafts["src/app.swift"] == nil }
        let outside = await failure { try await ReviewGit.save("no", to: "../outside.txt", in: changes.root, replacing: "") }
        await check("refuses a path outside the repository") { outside == .pathOutsideRoot("../outside.txt") && !FileManager.default.fileExists(atPath: ledger + "/../outside.txt") }

        write("let new = 1\n", "src/new.swift")
        await check("notices a new file") { model.changes?.uncommitted.contains { $0.path == "src/new.swift" } == true }
        runScript(#"cd "$1" && git add src && git commit -q -m "Commit from there""#, ledger)
        await check("notices a commit") { model.changes?.committed.contains { $0.path == "src/new.swift" } == true && model.changes?.uncommitted.map(\.path) == ["notes.md"] }
        await model.loadGraph()
        await check("lists commits") { model.graphCommits.prefix(2).map(\.subject) == ["Commit from there", "Add totals"] }
        if let sha = model.graphCommits.first?.sha { await model.openCommit(sha) }
        await check("opens a commit") { model.commitFiles.values.first?.map(\.path).sorted() == ["src/app.swift", "src/new.swift"] }

        await check("finds the other repository the session edited") { store.editedRepositories[sessionID]?.values.contains { MachinePath.isElsewhere($0) && $0.hasSuffix("/code/web") } == true && store.editedFiles[sessionID]?.contains { $0.hasSuffix("/notes/plan.md") } == true }
        await check("shows its changes") { store.sessionReviewModels.contains { $0.changes?.root.hasSuffix("/code/web") == true && $0.changes?.uncommitted.map(\.path) == ["index.html"] } }

        store.showReviewPane(.files)
        let files = store.filesModel(for: session)
        await check("lists files") { files.rows.map(\.entry.name) == ["src", ".gitignore", "icon.png", "notes.md", "README.md"] }
        files.toggle("src")
        await check("opens a folder") { files.rows.map(\.entry.path).contains("src/totals.swift") }
        files.showsIgnored = true
        await check("shows ignored files") { files.rows.contains { $0.entry.path == "build" && $0.entry.isIgnored } }
        files.showsIgnored = false
        write("late\n", "late.txt")
        await check("refreshes the files") { files.rows.contains { $0.entry.path == "late.txt" } }
        store.openFile("notes.md", in: files, review: model)
        await check("opens a file") { model.contents[ReviewDocument(path: "notes.md", compare: nil)]?.modified == .text("# Notes\n\n![icon](icon.png)\n") }
        store.rendersMarkdown = true
        try? await Task.sleep(for: .seconds(2))
        save("markdown")
        store.openFile("icon.png", in: files, review: model)
        let icon = try? await ReviewGit.imageFile("icon.png", in: changes.root)
        await check("reads an image") { icon != nil && icon == (try? Data(contentsOf: URL(filePath: ledger + "/icon.png"))) }
        try? await Task.sleep(for: .seconds(1))
        save("image")
        store.trashFile("late.txt", root: changes.root, in: model)
        await check("deletes a file") { !FileManager.default.fileExists(atPath: ledger + "/late.txt") }
        store.windowUndoManager?.undo()
        await check("puts it back") { read("late.txt") == "late\n" && store.windowUndoManager?.canRedo == true }

        let long = String(repeating: "a long line of text\n", count: 80_000)
        let isSaved = await failure { try await ReviewGit.save(long, to: "late.txt", in: changes.root, replacing: "late\n") } == nil
        await check("saves a file larger than one message") { isSaved && read("late.txt") == long }

        let spare = changes.root + ".worktrees/spare"
        await check("lists worktrees") { store.reviewWorktrees.values.contains { $0.map(\.path) == [changes.root, spare] } }
        store.showReviewPane(.changes)
        let refusal = await store.addReviewFolder(spare, to: sessionID)
        if let refusal { print("refused: \(refusal)") }
        await check("shows another worktree") { refusal == nil && store.sessionReviewModels.contains { $0.changes?.root == spare && $0.changes?.uncommitted.map(\.path) == ["spare.txt"] } }
        await check("finds the clone for a pull request") { store.localCheckout(of: "acme/ledger").map { MachinePath.isElsewhere($0) && $0.hasSuffix("/code/ledger") } == true && store.localCheckout(of: "acme/ledger", near: NSHomeDirectory()) == nil }
        let fetched = try? await ReviewGit.pullRequestFiles(number: 7, repository: "acme/ledger", base: "main", in: changes.root)
        await check("reads a pull request’s changes") { fetched?.files.map(\.path) == ["src/fix.swift"] }
        let worktree = await (try? PullRequestCheckout.prepare(root: changes.root, number: 7, head: PullRequestHead(branch: "fix-totals", owner: nil, isCrossRepository: false))) ?? ""
        await check("checks out a pull request") { worktree == changes.root + ".worktrees/fix-totals" && FileManager.default.fileExists(atPath: MachinePath.unwrapped(worktree) + "/src/fix.swift") && RepositoryRoot.resolve(worktree) == changes.root }

        await checkEcho(session: session, root: changes.root, check: check)

        let cut = Task { await failure { _ = try await ReviewGit.imageFile("build/large.png", in: changes.root) } }
        try? await Task.sleep(for: .milliseconds(100))
        connection.disconnect()
        let lost = await cut.value
        await check("fails a read when the connection is lost") { lost == .elsewhere(message: "The connection to Mac mini was lost.") }
        connection.connect()
        await check("reconnects to the files") { connection.isReady }
        write("again\n", "again.txt")
        await check("notices changes after it reconnects") { model.changes?.uncommitted.contains { $0.path == "again.txt" } == true && files.rows.contains { $0.entry.path == "again.txt" } }

        store.showReviewPane(.files)
        FileManager.default.createFile(atPath: MachinePath.unwrapped(connection.home ?? "") + "/stop", contents: nil)
        await check("says when the other Mac is not reachable") { model.error?.localizedDescription == "Mac mini is not connected." && files.failure == "Mac mini is not connected." }
        try? await Task.sleep(for: .seconds(1))
        save("files-offline")
        store.showReviewPane(.changes)
        try? await Task.sleep(for: .seconds(1))
        save("offline")
        await check("finds it again") { connection.isReady && store.activeSessions.contains { $0.id == sessionID } }
        try? await Task.sleep(for: .seconds(1))
        store.activate(.session(sessionID))
        store.showReviewPane(.changes)
        await check("reads the changes again") { store.primaryReviewModel?.error == nil && store.primaryReviewModel?.changes?.uncommitted.contains { $0.path == "again.txt" } == true }
    }

    private static func checkEcho(session: Tab, root: String, check: (_ label: String, _ condition: () -> Bool) async -> Void) async {
        func echo(_ text: String) async -> Duration {
            let start = ContinuousClock.now
            session.terminal.paste(text: text)
            while session.remote?.session.readViewportText()?.replacing("\n", with: "").contains(text) != true, start.duration(to: .now) < .seconds(10) { try? await Task.sleep(for: .milliseconds(2)) }
            return start.duration(to: .now)
        }

        var quiet: [Duration] = []
        for index in 0..<5 { await quiet.append(echo("quiet-\(index).")) }
        let start = ContinuousClock.now
        let reads = (0..<4).map { _ in Task { await (try? ReviewGit.imageFile("build/large.png", in: root))?.count } }
        let finished = Task {
            for read in reads { guard await read.value == 20_000_000 else { return Duration.zero } }
            return start.duration(to: .now)
        }
        var busy: [Duration] = []
        for index in 0..<5 { await busy.append(echo("busy-\(index).")) }
        let listing = ContinuousClock.now
        let listed = try? await MachineFiles.list(root)
        let small = listing.duration(to: .now)
        let total = await finished.value
        print("echo quiet \(quiet.max() ?? .zero), during four 20 MB reads \(busy.max() ?? .zero), small read \(small), reads took \(total)")
        await check("keeps the terminal quick during large reads") { total > .zero && listed?.isEmpty == false && (busy.max() ?? .seconds(10)) < .milliseconds(500) }
    }

    private static func failure(_ body: () async throws -> Void) async -> ReviewGitError? {
        do { try await body() } catch { return error as? ReviewGitError }
        return nil
    }

    private static func runScript(_ script: String, _ arguments: String...) {
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = ["-c", script, "sh"] + arguments
        try? process.run()
        process.waitUntilExit()
        if process.terminationStatus != 0 { fail("machine review script failed") }
    }
}
#endif
