import Foundation

actor AxeRunner {
    private var busy: Set<String> = []
    private var waiting: [String: [CheckedContinuation<Void, Never>]] = [:]

    static func locate(in searchPath: [String]) -> String? {
        searchPath.map { $0 + "/axe" }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    func run(executable: String, udid: String, arguments: [String], stdin: Data? = nil) async -> (status: Int32, output: String) {
        await acquire(udid)
        defer { release(udid) }

        let result = await SimctlRunner.run(executable: executable, arguments: arguments, stdin: stdin)
        guard result.status != 0, result.output.contains("remote automation session") else { return result }

        try? await Task.sleep(for: .seconds(3))
        return await SimctlRunner.run(executable: executable, arguments: arguments, stdin: stdin)
    }

    private func acquire(_ udid: String) async {
        guard !busy.insert(udid).inserted else { return }

        await withCheckedContinuation { waiting[udid, default: []].append($0) }
    }

    private func release(_ udid: String) {
        guard !(waiting[udid] ?? []).isEmpty else {
            busy.remove(udid)
            return
        }

        waiting[udid]?.removeFirst().resume()
    }
}
