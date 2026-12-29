public enum SimulatorCap: Equatable, Sendable {
    public struct Refusal: Codable, Equatable, Sendable {
        public let message: String
        public let oldestBootedByBerth: SimulatorDevice?
    }

    case allowed
    case refused(Refusal)

    public static func decision(booting udid: String?, devices: [SimulatorDevice], limit: Int, bootOrder: [String]) -> Self {
        let running = devices.filter(\.isBooted)
        guard running.count >= limit, !running.contains(where: { $0.udid == udid }) else { return .allowed }

        let names = running.map(\.name).joined(separator: ", ")
        let message = "Already running \(running.count) of \(limit) (\(names)). Shut one down first, or raise Maximum running simulators in Settings."
        let oldest = bootOrder.lazy.compactMap { booted in running.first { $0.udid == booted } }.first
        return .refused(Refusal(message: message, oldestBootedByBerth: oldest))
    }
}
