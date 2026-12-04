import BerthCore
import Foundation
import Testing

struct ForegroundCommandTests {
    @Test func readsTheCommandFromClaudesShellWrapper() {
        let script = "source /tmp/snapshot.sh 2>/dev/null || true && eval 'ffmpeg -ss 366 -i clip.mp4 | grep size' < /dev/null && pwd -P >| /tmp/claude-1a2b-cwd"

        #expect(ProcessShells.evalCommand(in: script) == "ffmpeg -ss 366 -i clip.mp4 | grep size")
    }

    @Test func rejoinsQuotesTheWrapperEscaped() {
        let script = "true && eval 'echo '\\''hi'\\'' | cat' < /dev/null && pwd -P >| /tmp/x"

        #expect(ProcessShells.evalCommand(in: script) == "echo 'hi' | cat")
    }

    @Test func keepsNewlinesOfAMultiLineCommand() {
        let script = "true && eval 'cd docs\nls' < /dev/null && pwd -P >| /tmp/x"

        #expect(ProcessShells.evalCommand(in: script) == "cd docs\nls")
    }

    @Test func aCommandThatOutlivedItsTimeoutIsNotAFailure() {
        let text = "ShellError: [still running] The command did not finish within its 90s timeout. It was NOT killed: it continues as background task bk7q2, and its output streams to /private/tmp/claude-501/x/tasks/bk7q2.output. Read that file."
        let call = ToolCall(use: RemoteEntry(id: "u", kind: .toolUse, text: "{}", toolID: "repl-error-1", name: "REPL"), result: RemoteEntry(id: "r", kind: .toolResult, text: text, toolID: "repl-error-1", isError: true))

        #expect(call.movedToBackgroundTask == "bk7q2")
        #expect(!call.isFailed)
        #expect(call.details.summary == ToolResultSummary(text: "Moved to background (task bk7q2)", moreLines: 0, isError: false))
    }

    @Test func otherScriptErrorsStayFailures() {
        let call = ToolCall(use: RemoteEntry(id: "u", kind: .toolUse, text: "{}", toolID: "repl-error-2", name: "REPL"), result: RemoteEntry(id: "r", kind: .toolResult, text: "ShellError: Command failed with exit code 1", toolID: "repl-error-2", isError: true))

        #expect(call.movedToBackgroundTask == nil)
        #expect(call.isFailed)
        #expect(call.details.summary?.isError == true)
    }

    @Test func ignoresShellsThatAreNotTheWrapper() {
        #expect(ProcessShells.evalCommand(in: "echo hello") == nil)
        #expect(ProcessShells.evalCommand(in: "true && eval '' < /dev/null") == nil)
        #expect(ProcessShells.evalCommand(in: "true && eval 'unterminated") == nil)
    }
}
