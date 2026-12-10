import Foundation

public enum PullRequestCommand {
    public static func links(in text: String) -> [PullRequestLink] {
        guard text.contains("gh pr") || text.contains("/pull/") else { return [] }

        let urls = text.matches(of: /github\.com\/([A-Za-z0-9_.-]+)\/([A-Za-z0-9_.-]+)\/pull\/([0-9]+)(?![0-9])/).compactMap { match in
            Int(match.3).map { PullRequestLink(repository: "\(match.1)/\(match.2)", number: $0) }
        }
        let commands = text.matches(of: /gh\s+pr\s+(?:view|diff|checkout|review|checks|comment|ready|merge|edit|close|reopen|update-branch)\b([^\n;&|]*)/).compactMap { match -> PullRequestLink? in
            let arguments = match.1
            guard let number = arguments.firstMatch(of: /(?:^|\s)#?([0-9]+)(?=\s|$)/).flatMap({ Int($0.1) }),
                  let repository = arguments.firstMatch(of: /(?:--repo[=\s]+|-R\s*)["']?([A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+)/)?.1
            else { return nil }

            return PullRequestLink(repository: String(repository), number: number)
        }
        return (urls + commands).reduce(into: []) { links, link in
            if !links.contains(link) { links.append(link) }
        }
    }
}
