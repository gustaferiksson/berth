import BerthCore
import Foundation

extension ControlService {
    private static let needsAXe = "Input needs AXe. Install it with: brew install axe"

    func simulator(_ request: ControlRequest, for caller: UUID) async -> ControlResponse {
        guard let session = browserSession(for: caller) else { return .failure("Only an agent session tab, or a terminal it opened, has a simulator") }
        guard UserDefaults.standard.bool(forKey: SimulatorSettings.enabledKey) else { return .failure("The Simulator is off in Berth’s Settings") }

        let model = store.localSimulator
        let key = BrowserModel.key(of: session)
        let summary = session.sessionID.flatMap { store.sessionsByID[$0] }
        let title = summary?.title ?? URL(filePath: session.cwd).lastPathComponent
        if let denial = await model.access.authorize(key: key, title: title, session: summary, folder: session.cwd, url: nil) { return .failure(denial) }

        await model.detect()
        guard model.hasSimctl else { return .failure("Xcode’s simctl isn’t available. Install Xcode and select it with xcode-select") }

        model.errorMessage = nil
        if let error = await model.refresh() { return .failure(error.message) }

        if request.operation == .simBoot { return await bootSimulator(request, key: key) }

        let devices = model.devices
        let sessionUDID = model.ownership.sessionDevice(for: key)
        if request.operation == .simDevices {
            return ControlResponse(devices: devices.map { ControlSimulatorDevice(id: $0.udid, name: $0.name, runtime: $0.runtimeName, state: model.state(of: $0), isSession: $0.udid == sessionUDID) })
        }

        guard let device = model.selectedDevice(for: key) else { return .failure("This session has no simulator. Run berth sim boot to get one") }

        switch request.operation {
        case .simShutdown:
            guard device.isBooted else { return .failure("\(device.name) is already shut down") }

            return await finish(model, success: "Shut down \(device.name)") { await model.shutdown(udid: device.udid) }

        case .simDelete:
            guard model.ownership.canDelete(session: key, udid: device.udid) else {
                return .failure("Berth only deletes simulators it created for this session, and \(device.name) isn’t one. Use berth sim shutdown instead")
            }

            return await finish(model, success: "Deleted \(device.name)") {
                if device.isBooted { await model.shutdown(udid: device.udid) }
                if model.errorMessage == nil { await model.delete(udid: device.udid, for: key) }
            }

        default: break
        }
        let isInput = [.simSnapshot, .simTap, .simType, .simSwipe, .simButton, .simHinge].contains(request.operation)
        if isInput, !model.hasAXe { return .failure(Self.needsAXe) }
        guard device.isBooted else { return .failure("\(device.name) is \(model.state(of: device).lowercased()). Run berth sim boot first") }

        return isInput ? await input(request, to: device) : await simctl(request, on: device)
    }

    private func finish(_ model: SimulatorModel, success: String, action: () async -> Void) async -> ControlResponse {
        model.errorMessage = nil
        await action()
        return model.errorMessage.map(ControlResponse.failure) ?? ControlResponse(text: success)
    }

    private func bootSimulator(_ request: ControlRequest, key: String) async -> ControlResponse {
        let model = store.localSimulator
        let targetUDID: String?
        if let target = request.target {
            let udid: String
            switch model.ownership.resolve(nameOrUDID: target, devices: model.devices) {
            case let .failure(error): return .failure(error.message)

            case let .success(resolved): udid = resolved
            }
            guard model.ownership.canAct(session: key, udid: udid) else {
                let owned = model.devices.filter { model.ownership.canAct(session: key, udid: $0.udid) }.map { "\($0.name) \($0.udid)" }
                let choices = owned.isEmpty ? "Berth has none for you yet, run berth sim boot to create one" : "Devices you can use: " + owned.joined(separator: ", ")
                return .failure("\(target) wasn’t created or picked for Berth. \(choices)")
            }

            targetUDID = udid
        } else if let current = model.selectedDevice(for: key) {
            targetUDID = current.udid
        } else {
            if let refusal = model.refuseBootIfAtCap(udid: nil) { return .failure(refusal.message) }

            targetUDID = nil
        }
        switch await model.boot(udid: targetUDID, for: key) {
        case let .failure(error): return .failure(error.message)

        case let .success(udid):
            if store.canShowAgentSimulator(in: key) { store.showSimulatorPane() }
            return ControlResponse(text: "Booted \(model.devices.first { $0.udid == udid }?.name ?? udid) (\(udid))")
        }
    }

    private func simctl(_ request: ControlRequest, on device: SimulatorDevice) async -> ControlResponse {
        let udid = device.udid
        let arguments: [String]
        var timeout = Duration.seconds(30)
        switch request.operation {
        case .simScreenshot:
            guard let path = request.path, path.hasPrefix("/") else { return .failure("Missing absolute screenshot path") }

            switch await store.localSimulator.writeScreenshot(of: udid, to: path) {
            case let .success(path): return ControlResponse(text: path)
            case let .failure(error): return .failure(error.message)
            }

        case .simInstall:
            guard let path = request.path, path.hasSuffix(".app") else {
                return .failure("Pass the path of a built .app folder")
            }

            let isAppFolder = await Task.detached {
                var isDirectory: ObjCBool = false
                return assertingOffMain { FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) } && isDirectory.boolValue
            }.value
            guard isAppFolder else {
                return .failure("Pass the path of a built .app folder")
            }

            arguments = ["install", udid, path]
            timeout = .seconds(120)

        case .simLaunch:
            guard let bundle = request.target, bundle.wholeMatch(of: /[A-Za-z0-9.-]+/) != nil else { return .failure("Pass one bundle id such as com.example.app") }

            arguments = ["launch", udid, bundle] + (request.arguments ?? [])

        case .simOpenURL:
            guard let url = request.url.flatMap(URL.init(string:)), SimulatorOpenURL.allows(url) else { return .failure("Pass one http, https or app URL") }

            arguments = ["openurl", udid, url.absoluteString]

        case .simAppearance:
            guard let appearance = request.text.flatMap(SimulatorAppearance.init(rawValue:)) else { return .failure("Pass light or dark") }

            switch await SimulatorModel.setAppearance(appearance, of: udid) {
            case let .success(output): return ControlResponse(text: output)
            case let .failure(error): return .failure(error.message)
            }

        case .simLog:
            guard let seconds = request.lastSeconds, (1...86_400).contains(seconds) else { return .failure("Pass a duration from 1 second to 24 hours") }

            var logArguments = ["spawn", udid, "log", "show", "--last", "\(seconds)s", "--style", "compact"]
            if let process = request.process {
                guard process.wholeMatch(of: /[A-Za-z0-9_. -]+/) != nil else { return .failure("A process name uses letters, digits, spaces, dots, dashes and underscores") }

                logArguments += ["--predicate", #"process == "\#(process)""#]
            }
            arguments = logArguments

        default: return .failure("Unknown simulator operation")
        }
        let result = await SimctlRunner.run(arguments: ["simctl"] + arguments, timeout: timeout)
        guard result.status == 0 else { return .failure(result.output.isEmpty ? "simctl failed" : result.output) }

        let output = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        switch request.operation {
        case .simInstall: return ControlResponse(text: "Installed \(URL(filePath: request.path ?? "").lastPathComponent) on \(device.name)")

        case .simLog:
            let tail = output.split(separator: "\n", omittingEmptySubsequences: false).suffix(200).joined(separator: "\n")
            let capped = String(decoding: tail.utf8.suffix(65_536), as: UTF8.self)
            return ControlResponse(text: capped.isEmpty ? "No log lines in that window" : capped)

        default: return ControlResponse(text: output.isEmpty ? "Done" : output)
        }
    }

    private func input(_ request: ControlRequest, to device: SimulatorDevice) async -> ControlResponse {
        let model = store.localSimulator
        let udid = device.udid
        if request.operation == .simSnapshot {
            switch await model.runAxe(udid: udid, arguments: ["describe-ui", "--udid", udid]) {
            case let .failure(error): return .failure(error.message)

            case let .success(json):
                let outline = AXeOutline.render(Data(json.utf8))
                return outline.isEmpty ? .failure("The screen has no readable elements") : ControlResponse(text: outline)
            }
        }
        if request.operation == .simHinge {
            guard let hinge = request.text.flatMap(SimulatorHinge.init(rawValue:)) else { return .failure("Pass open or closed") }

            switch await model.setHinge(hinge, of: udid) {
            case let .failure(error): return .failure(error.message)
            case .success: return ControlResponse(text: "\(device.name) is \(hinge.rawValue)")
            }
        }
        guard let input = request.input else { return .failure("Missing input") }

        do {
            try input.validate()
        } catch let error as SimulatorError {
            return .failure(error.message)
        } catch {
            return .failure(error.localizedDescription)
        }

        let command = AXeCommand.arguments(for: input, udid: udid)
        switch await model.runAxe(udid: udid, arguments: command.arguments, stdin: command.stdin) {
        case let .failure(error): return .failure(error.message)

        case let .success(output):
            await model.refreshFrame(of: udid)
            let text = output.trimmingCharacters(in: .whitespacesAndNewlines)
            return ControlResponse(text: text.isEmpty ? "Done" : text)
        }
    }
}
