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

        var result = await SimctlRunner.run(executable: executable, arguments: arguments, stdin: stdin)
        for _ in 0..<3 where result.status != 0 && result.output.contains("remote automation session") {
            try? await Task.sleep(for: .seconds(4))
            result = await SimctlRunner.run(executable: executable, arguments: arguments, stdin: stdin)
        }
        return result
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
