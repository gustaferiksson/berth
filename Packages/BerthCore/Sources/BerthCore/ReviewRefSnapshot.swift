import Foundation

struct ReviewRefSnapshot {
    struct Current {
        let branch: String
        let sha: String
        let upstream: String?
        let mergeRef: String?
    }

    static let defaultNames: Set = ["origin/main", "origin/master", "main", "master"]

    let current: Current?
    let existing: Set<String>
    let originHead: String?

    static func read(in root: String) async -> Self? {
        let format = "%(HEAD)%00%(refname)%00%(objectname)%00%(upstream:short)%00%(upstream:remoteref)%00%(symref:short)"
        let patterns = ["refs/heads", "refs/remotes/origin/HEAD", "refs/remotes/origin/main", "refs/remotes/origin/master"]
        guard let output = try? await ReviewGit.git(["for-each-ref", "--format=\(format)"] + patterns, in: root) else { return nil }

        var current: Current?
        var existing: Set<String> = []
        var originHead: String?
        for record in output.split(separator: 10) {
            let fields = record.split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
            guard fields.count == 6 else { continue }

            let name = fields[1]
            if name == "refs/remotes/origin/HEAD" {
                originHead = fields[5].isEmpty ? nil : fields[5]
            } else if name.hasPrefix("refs/heads/") {
                let branch = String(name.dropFirst("refs/heads/".count))
                existing.insert(branch)
                if fields[0] == "*" { current = Current(branch: branch, sha: fields[2], upstream: fields[3].isEmpty ? nil : fields[3], mergeRef: fields[4].isEmpty ? nil : fields[4]) }
            } else if name.hasPrefix("refs/remotes/") {
                existing.insert(String(name.dropFirst("refs/remotes/".count)))
            }
        }
        return Self(current: current, existing: existing, originHead: originHead)
    }

    func resolves(_ candidate: String) -> Bool? {
        if existing.contains(candidate) { return true }

        return Self.defaultNames.contains(candidate) ? false : nil
    }
}
