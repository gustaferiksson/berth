import Foundation

public struct MCPServer: Sendable {
    public typealias Send = @Sendable (ControlRequest) throws -> ControlResponse

    static let fallbackProtocol = "2025-06-18"
    static let claudeClient = "claude-code"

    private let identity: (socket: String, token: String, tab: String)?
    private let send: Send
    private let hasChannels: Bool
    private let projectInstructions: String?
    private let isClaudeProject: Bool

    public init(environment: [String: String], send: Send? = nil) {
        // Claude evaluates no feature flags under these, and channels are one
        hasChannels = environment[ControlEnvironment.channels] == "1" && !["DO_NOT_TRACK", "DISABLE_TELEMETRY", "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC"].contains { !["", "0", "false"].contains(environment[$0]?.lowercased() ?? "") }
        projectInstructions = environment[CodexLaunch.instructionsVariable]
        isClaudeProject = environment[ClaudeLaunch.instructionsVariable] != nil
        if let socket = environment[ControlEnvironment.socket], let token = environment[ControlEnvironment.token], let tab = environment[ControlEnvironment.tab] {
            identity = (socket, token, tab)
            self.send = send ?? { try ControlClient.send($0, socketPath: socket) }
        } else {
            identity = nil
            self.send = send ?? { _ in .failure("Not inside a Berth tab") }
        }
    }

    public static func run(environment: [String: String]) {
        let server = Self(environment: environment)
        let output = NSLock()
        let write: @Sendable (String) -> Void = { line in
            output.withLock { FileHandle.standardOutput.write(Data((line + "\n").utf8)) }
        }
        let group = DispatchGroup()
        var isClaude = false
        while let line = readLine(strippingNewline: true) {
            let message = try? JSONDecoder().decode(Message.self, from: Data(line.utf8))
            if message?.method == "initialize" { isClaude = message?.params?.clientInfo?.name == claudeClient && server.hasChannels }
            if message?.method == "notifications/initialized", isClaude { Task.detached { await server.forwardResults(to: write) } }

            group.enter()
            DispatchQueue.global().async {
                defer { group.leave() }

                guard let reply = server.respond(to: line) else { return }

                write(reply)
            }
        }
        group.wait()
    }

    public func forwardResults(to write: (String) -> Void) async {
        guard let identity else { return }

        while true {
            guard let response = try? send(ControlRequest(token: identity.token, caller: identity.tab, operation: .delegateInbox)) else {
                try? await Task.sleep(for: .seconds(2))
                continue
            }
            guard response.succeeded else { return }

            for message in response.messages ?? [] {
                let result = DelegatePolicy.results(in: message).first
                let meta = ["delegate_id": result?.delegateId, "status": result?.status.rawValue].compactMapValues(\.self)
                if let line = Self.json(ChannelNotification(params: .init(content: message, meta: meta))) { write(line) }
            }
        }
    }

    public func respond(to line: String) -> String? {
        guard let message = try? JSONDecoder().decode(Message.self, from: Data(line.utf8)) else {
            return Self.json(Reply(id: nil, error: RPCError(code: -32_700, message: "Parse error")))
        }
        guard let id = message.id else { return nil }

        switch message.method {
        case "initialize":
            let isClaude = message.params?.clientInfo?.name == Self.claudeClient
            let instructions = isClaude ? hasChannels ? DelegatePolicy.channelInstructions : isClaudeProject ? DelegatePolicy.closedChannelInstructions : nil : projectInstructions
            return Self.json(Reply(id: id, result: InitializeResult(protocolVersion: message.params?.protocolVersion ?? Self.fallbackProtocol, instructions: instructions)))

        case "ping":
            return Self.json(Reply(id: id, result: [String: String]()))

        case "tools/list":
            let isInProject = identity.map { (try? send(ControlRequest(token: $0.token, caller: $0.tab, operation: .project)))?.succeeded == true } ?? false
            return Self.json(Reply(id: id, result: ["tools": Self.tools + (isInProject ? Self.projectTools : [])]))

        case "tools/call":
            return Self.json(Reply(id: id, result: call(message.params)))

        default:
            return Self.json(Reply(id: id, error: RPCError(code: -32_601, message: "Method not found")))
        }
    }

    private func call(_ params: Params?) -> ToolResult {
        guard let params, let name = params.name, (Self.tools + Self.projectTools).contains(where: { $0.name == name }) else { return .failure("Unknown tool \(params?.name ?? "")") }
        guard let identity else {
            return name == "berth_capabilities" ? .text(Self.outsideBerth) : .failure("\(name) only works in a session that Berth started. Berth sets BERTH_TAB_ID, BERTH_SOCKET and BERTH_TOKEN for its own tabs, and this process has none of them. Turn on Agent control in Berth's Settings, General, and open the session from Berth.")
        }

        let request: ControlRequest
        let result = params.arguments.flatMap { Self.request(for: name, $0, token: identity.token, caller: identity.tab) }
        switch result {
        case let .success(built): request = built
        case let .failure(error): return .failure(error.message)
        }
        do {
            let response = try send(request)
            guard response.succeeded else { return .failure(response.error ?? "failed") }

            return .text(Self.json(response.capabilities) ?? Self.json(response.delegate) ?? Self.json(response.delegates) ?? Self.json(response.projectTasks) ?? "{}")
        } catch {
            return .failure("Can't reach Berth (\(error)). Is Agent control on in Berth's Settings, General?")
        }
    }

    private struct ArgumentError: Error {
        let message: String
    }

    private static func request(for tool: String, _ arguments: Arguments, token: String, caller: String) -> Result<ControlRequest, ArgumentError> {
        switch tool {
        case "berth_capabilities":
            return .success(ControlRequest(token: token, caller: caller, operation: .capabilities))

        case "delegate_list":
            return .success(ControlRequest(token: token, caller: caller, operation: .delegateList))

        case "delegate_task":
            guard let prompt = arguments.prompt, prompt.contains(where: { !$0.isWhitespace }) else { return .failure(ArgumentError(message: "prompt is required, and the delegate sees nothing else")) }

            let agent = arguments.harness.map { Agent(rawValue: $0) }
            if let agent, agent == nil { return .failure(ArgumentError(message: "harness must be claude, codex or antigravity")) }
            if let mode = arguments.mode, mode != "async", mode != "wait" { return .failure(ArgumentError(message: "mode must be async or wait")) }

            let options = ControlDelegateOptions(model: arguments.model, effort: arguments.effort, title: arguments.title, isolation: arguments.isolation, permission: arguments.permission, waits: arguments.mode == "wait")
            return .success(ControlRequest(token: token, caller: caller, operation: .delegateTask, cwd: arguments.cwd, text: prompt, timeout: arguments.timeoutSec, agent: agent ?? nil, delegate: options))

        case "project_update_task":
            guard let key = arguments.key else { return .failure(ArgumentError(message: "key is required")) }

            let task = ControlProjectTask(key: key, status: arguments.status, title: arguments.title, pullRequests: arguments.pullRequests)
            return .success(ControlRequest(token: token, caller: caller, operation: .projectUpdateTask, projectTask: task))

        case "project_set_questions":
            guard let questions = arguments.questions else { return .failure(ArgumentError(message: "questions is required. Pass an empty array to clear the list")) }

            return .success(ControlRequest(token: token, caller: caller, operation: .projectSetQuestions, questions: questions))

        default:
            guard let id = arguments.delegateId, !id.isEmpty else { return .failure(ArgumentError(message: "delegateId is required")) }

            switch tool {
            case "delegate_status": return .success(ControlRequest(token: token, caller: caller, operation: .delegateStatus, tab: id))
            case "delegate_wait": return .success(ControlRequest(token: token, caller: caller, operation: .delegateWait, tab: id, timeout: arguments.timeoutSec))
            case "delegate_cancel": return .success(ControlRequest(token: token, caller: caller, operation: .delegateCancel, tab: id))
            default:
                guard let text = arguments.text, !text.isEmpty else { return .failure(ArgumentError(message: "text is required")) }

                return .success(ControlRequest(token: token, caller: caller, operation: .delegateSend, tab: id, text: text))
            }
        }
    }

    private static func json(_ value: (some Encodable)?) -> String? {
        guard let value else { return nil }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(value)).map { String(decoding: $0, as: UTF8.self) }
    }

    private static let outsideBerth = #"{"insideBerth":false,"message":"This process was not started by a Berth tab, so no sessions can be delegated to. delegate_task and the other delegate tools work only in a session that Berth started with Agent control on."}"#

    private struct Message: Decodable {
        let id: RPCID?
        let method: String?
        let params: Params?
    }

    private struct Params: Decodable {
        struct Client: Decodable {
            let name: String?
        }

        enum CodingKeys: String, CodingKey { case name, arguments, protocolVersion, clientInfo }

        let name: String?
        let arguments: Result<Arguments, ArgumentError>
        let protocolVersion: String?
        let clientInfo: Client?

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            name = try container.decodeIfPresent(String.self, forKey: .name)
            protocolVersion = try container.decodeIfPresent(String.self, forKey: .protocolVersion)
            clientInfo = try container.decodeIfPresent(Client.self, forKey: .clientInfo)
            do {
                arguments = try .success(container.decodeIfPresent(Arguments.self, forKey: .arguments) ?? Arguments())
            } catch let DecodingError.typeMismatch(_, context), let DecodingError.valueNotFound(_, context) {
                arguments = .failure(ArgumentError(message: "\(context.codingPath.dropFirst(2).first?.stringValue ?? "arguments") has the wrong type. \(context.debugDescription)"))
            }
        }
    }

    private struct ChannelNotification: Encodable {
        struct Params: Encodable {
            let content: String
            let meta: [String: String]
        }

        let jsonrpc = "2.0"
        let method = "notifications/claude/channel"
        let params: Params
    }

    private struct Arguments: Decodable {
        var prompt: String?
        var harness: String?
        var model: String?
        var effort: String?
        var title: String?
        var isolation: String?
        var cwd: String?
        var permission: String?
        var mode: String?
        var timeoutSec: Double?
        var delegateId: String?
        var text: String?
        var key: String?
        var status: String?
        var pullRequests: [String]?
        var questions: [String]?
    }

    private enum RPCID: Codable {
        case number(Int)
        case string(String)

        init(from decoder: any Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let number = try? container.decode(Int.self) { self = .number(number) } else { self = try .string(container.decode(String.self)) }
        }

        func encode(to encoder: any Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case let .number(number): try container.encode(number)
            case let .string(string): try container.encode(string)
            }
        }
    }

    private struct RPCError: Encodable {
        let code: Int
        let message: String
    }

    private struct Reply<Result: Encodable>: Encodable {
        let jsonrpc = "2.0"
        let id: RPCID?
        var result: Result?
        var error: RPCError?

        init(id: RPCID?, result: Result) {
            self.id = id
            self.result = result
        }

        init(id: RPCID?, error: RPCError) where Result == [String: String] {
            self.id = id
            self.error = error
        }

        func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(jsonrpc, forKey: .jsonrpc)
            try container.encode(id, forKey: .id)
            try container.encodeIfPresent(result, forKey: .result)
            try container.encodeIfPresent(error, forKey: .error)
        }

        enum CodingKeys: String, CodingKey { case jsonrpc, id, result, error }
    }

    private struct InitializeResult: Encodable {
        struct Capabilities: Encodable {
            let tools = [String: String]()
            let experimental = ["claude/channel": [String: String]()]
        }

        struct ServerInfo: Encodable {
            let name = "berth"
            let version = "1"
        }

        let protocolVersion: String
        let capabilities = Capabilities()
        let serverInfo = ServerInfo()
        let instructions: String?
    }

    private struct ToolResult: Encodable {
        struct Content: Encodable {
            let type = "text"
            let text: String
        }

        let content: [Content]
        let isError: Bool

        static func text(_ text: String) -> Self {
            Self(content: [Content(text: text)], isError: false)
        }

        static func failure(_ message: String) -> Self {
            Self(content: [Content(text: message)], isError: true)
        }
    }

    private struct Tool: Encodable {
        let name: String
        let description: String
        let inputSchema: JSONSchema
    }

    private struct JSONSchema: Encodable {
        struct Property: Encodable {
            struct Items: Encodable {
                let type = "string"
            }

            let type: String
            let description: String
            var enumeration: [String]?
            var items: Items?

            enum CodingKeys: String, CodingKey { case type, description, enumeration = "enum", items }
        }

        let type = "object"
        let properties: [String: Property]
        let required: [String]
    }

    private static let delegateID = JSONSchema.Property(type: "string", description: "The delegateId that delegate_task returned")
    private static let waitSeconds = JSONSchema.Property(type: "number", description: "Seconds to wait, at most \(Int(DelegatePolicy.maxWaitSeconds)). A timeout never cancels the delegate")

    private static let tools = [
        Tool(name: "berth_capabilities", description: "Lists the harnesses, models, efforts, isolation modes and limits that delegate_task accepts in this Berth. Call it before delegating to a different harness or model.", inputSchema: JSONSchema(properties: [:], required: [])),
        Tool(
            name: "delegate_task",
            description: #"Starts a subagent in Berth for work whose result comes back to you. The delegate sees only your prompt, so put everything it needs in it. Berth returns a delegateId immediately, then sends you the result when the delegate finishes. Keep working or end your turn without polling. Use mode wait only for short work. Prefer your own subagents for short same-harness work. Use delegate_task for another harness, a worktree, or longer subagent work. When the user asks to hand off, hand over or start a new session, run berth open-session --agent <agent> --cwd <dir> -- "<prompt>" instead. Include all context in the prompt and omit --background so the user lands in the new session and runs it themselves. Do not wait for that session or report on its work."#,
            inputSchema: JSONSchema(properties: [
                "prompt": .init(type: "string", description: "The complete task. The delegate sees nothing else from this conversation"),
                "harness": .init(type: "string", description: "Which agent runs it. Defaults to your own harness", enumeration: ["claude", "codex", "antigravity"]),
                "model": .init(type: "string", description: "A model slug from berth_capabilities. Defaults to the harness's default"),
                "effort": .init(type: "string", description: "A reasoning effort from berth_capabilities"),
                "title": .init(type: "string", description: "A short label for the delegate in results and lists"),
                "isolation": .init(type: "string", description: "worktree starts the delegate in its own git worktree. Defaults to shared, your folder", enumeration: ["shared", "worktree"]),
                "cwd": .init(type: "string", description: "An existing folder to run in. Defaults to your folder"),
                "permission": .init(type: "string", description: "inherit is the only value: a plan-mode parent starts the delegate in plan mode", enumeration: ["inherit"]),
                "mode": .init(type: "string", description: "async returns at once. wait holds for up to timeoutSec", enumeration: ["async", "wait"]),
                "timeoutSec": waitSeconds,
            ], required: ["prompt"])
        ),
        Tool(name: "delegate_status", description: "Returns a delegate's status (starting, working, waiting, idle, failed, cancelled, takenOver), its latest summary and any pending question. Berth already messages you when a delegate finishes, so call this only when you need it now.", inputSchema: JSONSchema(properties: ["delegateId": delegateID], required: ["delegateId"])),
        Tool(name: "delegate_wait", description: "Blocks for up to timeoutSec (at most \(Int(DelegatePolicy.maxWaitSeconds))) until a delegate finishes or needs an answer, then returns its status. A timeout does not cancel the delegate and Berth still messages you when it finishes.", inputSchema: JSONSchema(properties: ["delegateId": delegateID, "timeoutSec": waitSeconds], required: ["delegateId"])),
        Tool(name: "delegate_send", description: "Sends a follow-up message to a delegate that is idle. The reply comes back to you the same way as the first result.", inputSchema: JSONSchema(properties: ["delegateId": delegateID, "text": .init(type: "string", description: "The follow-up message")], required: ["delegateId", "text"])),
        Tool(name: "delegate_cancel", description: "Interrupts a delegate and closes its tab. Its transcript stays in Berth's sidebar if it got as far as writing one.", inputSchema: JSONSchema(properties: ["delegateId": delegateID], required: ["delegateId"])),
        Tool(name: "delegate_list", description: "Lists the delegates you started with their status.", inputSchema: JSONSchema(properties: [:], required: [])),
    ]

    private static let projectTools = [
        Tool(
            name: "project_update_task",
            description: "Adds or updates one task in this Berth project's task list, which the user sees on their Mac and iPhone. Call it when a task starts and whenever its status, title or pull requests change. Omitted fields keep their value. Returns the whole task list with the state and checks of every pull request.",
            inputSchema: JSONSchema(properties: [
                "key": .init(type: "string", description: "The task's stable key, at most 64 characters without spaces. Reuse it for every update. A delegate uses the key it was given"),
                "status": .init(type: "string", description: "Required for a new task", enumeration: ["todo", "doing", "blocked", "done"]),
                "title": .init(type: "string", description: "A short title including the repository, at most 300 characters. Required for a new task"),
                "pullRequests": .init(type: "array", description: "GitHub pull request URLs to add to those already on the task", items: .init()),
            ], required: ["key"])
        ),
        Tool(
            name: "project_set_questions",
            description: "Replaces the list of decisions that wait on the user in this Berth project. Only the project's orchestrator can call it. Pass every open question each time, and an empty array once all are answered.",
            inputSchema: JSONSchema(properties: [
                "questions": .init(type: "array", description: "One entry per decision with the question, its consequence and your recommendation, at most 1000 characters each", items: .init()),
            ], required: ["questions"])
        ),
    ]
}
