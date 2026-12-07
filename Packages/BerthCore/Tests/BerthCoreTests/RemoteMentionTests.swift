import BerthCore
import Foundation
import Testing

struct RemoteMentionTests {
    @Test func mentionsRoundTrip() throws {
        var entry = RemoteEntry(id: "1", kind: .prompt, text: "@/work/Option Agreement.pdf")
        entry.mentions = [RemoteMention(token: entry.text, name: "Option Agreement.pdf", exists: true, isDirectory: false)]

        let encoded = try JSONEncoder().encode(entry)
        #expect(try JSONDecoder().decode(RemoteEntry.self, from: encoded) == entry)
    }

    @Test func entriesWithoutMentionsDecodeAndOmitTheKeyWhenEncoded() throws {
        let json = Data(#"{"id":"1","kind":"prompt","text":"Hello","isError":false}"#.utf8)
        let entry = try JSONDecoder().decode(RemoteEntry.self, from: json)
        #expect(entry.mentions == nil)

        let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(entry))
        let fields = try #require(object as? [String: Any])
        #expect(fields["mentions"] == nil)
    }

    @Test func entriesWithUnknownKeysDecode() throws {
        let json = Data(#"{"id":"1","kind":"prompt","text":"Hello","isError":false,"futureField":{"value":true}}"#.utf8)
        let entry = try JSONDecoder().decode(RemoteEntry.self, from: json)
        #expect(entry == RemoteEntry(id: "1", kind: .prompt, text: "Hello"))
    }

    @Test func resolvesUnquotedSpacesAndKeepsProseMentionsInOrder() {
        let document = "/Users/x/Library/Mobile Documents/com~apple~CloudDocs/Folder/Option Agreement.pdf"
        let text = """
        @\(document) @./Reports @./missing.pdf why?
        ```sh
        @./Reports
        ```
        <pasted_content> @./Reports </pasted_content>
        """
        let entry = RemoteEntry(id: "1", kind: .prompt, text: text)
        let resolved = FileMentions.resolve(entry, folder: "/work") { path in
            (path == document || path == "/work/Reports", path == "/work/Reports")
        }

        #expect(resolved.text == text)
        #expect(resolved.mentions == [
            RemoteMention(token: "@\(document)", name: "Option Agreement.pdf", exists: true, isDirectory: false),
            RemoteMention(token: "@./Reports", name: "Reports", exists: true, isDirectory: true),
            RemoteMention(token: "@./missing.pdf", name: "missing.pdf", exists: false, isDirectory: false),
        ])
    }

    @Test func onlyProsePromptsGetMentions() {
        let entries = [
            RemoteEntry(id: "1", kind: .prompt, text: "@./file", name: "bash"),
            RemoteEntry(id: "2", kind: .prompt, text: "@./file", name: "slash"),
            RemoteEntry(id: "3", kind: .reply, text: "@./file"),
            RemoteEntry(id: "4", kind: .prompt, text: "user@example.com"),
        ]
        for entry in entries {
            #expect(FileMentions.resolve(entry, folder: "/work") { _ in (true, false) }.mentions == nil)
        }
    }
}
