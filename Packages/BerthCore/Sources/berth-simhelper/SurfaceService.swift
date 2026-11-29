import Darwin
import Dispatch
import IOSurface

final class SurfaceService {
    private typealias BootstrapRegister = @convention(c) (mach_port_t, UnsafePointer<CChar>, mach_port_t, UInt64) -> kern_return_t
    private typealias Request = (header: mach_msg_header_t, trailer: mach_msg_trailer_t)
    private typealias Reply = (header: mach_msg_header_t, body: mach_msg_body_t, port: mach_msg_port_descriptor_t)

    private let receive: mach_port_t
    private let source: any DispatchSourceMachReceive
    private let frames: SimulatorFrames

    init(name: String, frames: SimulatorFrames) throws {
        guard !name.isEmpty, name.utf8.count < 128, !name.utf8.contains(0) else {
            throw HelperFailure("Invalid Mach service name")
        }

        let register: BootstrapRegister = try loadSymbol("bootstrap_register2")
        var port = mach_port_t()
        try Self.check(mach_port_allocate(mach_task_self_, MACH_PORT_RIGHT_RECEIVE, &port), operation: "Allocate Mach receive port")
        do {
            try Self.check(mach_port_insert_right(mach_task_self_, port, port, mach_msg_type_name_t(MACH_MSG_TYPE_MAKE_SEND)), operation: "Insert Mach send right")
            defer { mach_port_deallocate(mach_task_self_, port) }

            let result = name.withCString { register(bootstrap_port, $0, port, 0) }
            guard result == KERN_SUCCESS else {
                throw HelperFailure("Register Mach service \(name) failed with bootstrap status \(result)")
            }
        } catch {
            Self.releaseReceiveRight(port)
            throw error
        }

        receive = port
        self.frames = frames
        source = DispatchSource.makeMachReceiveSource(port: port, queue: DispatchQueue(label: "berth.simhelper.surface"))
        source.setEventHandler { [weak self] in self?.receiveRequests() }
        source.setCancelHandler { [port] in Self.releaseReceiveRight(port) }
        source.activate()
    }

    deinit { source.cancel() }

    private static func releaseReceiveRight(_ port: mach_port_t) {
        mach_port_mod_refs(mach_task_self_, port, MACH_PORT_RIGHT_RECEIVE, -1)
    }

    private static func check(_ result: kern_return_t, operation: String) throws {
        guard result == KERN_SUCCESS else {
            throw HelperFailure("\(operation). \(String(cString: mach_error_string(result)))")
        }
    }

    private func receiveRequests() {
        var request: Request = (mach_msg_header_t(), mach_msg_trailer_t())
        while true {
            let result = withUnsafeMutableBytes(of: &request) { bytes in
                mach_msg(bytes.baseAddress?.assumingMemoryBound(to: mach_msg_header_t.self), MACH_RCV_MSG | MACH_RCV_TIMEOUT, 0, mach_msg_size_t(bytes.count), receive, 0, 0)
            }
            switch result {
            case MACH_MSG_SUCCESS:
                let bits = request.header.msgh_bits
                guard request.header.msgh_size == MemoryLayout<mach_msg_header_t>.size,
                      bits & MACH_MSGH_BITS_COMPLEX == 0,
                      bits & 0xFF == mach_msg_bits_t(MACH_MSG_TYPE_MOVE_SEND_ONCE),
                      request.header.msgh_remote_port != MACH_PORT_NULL else {
                    mach_msg_destroy(&request.header)
                    continue
                }

                reply(to: request.header.msgh_remote_port)

            case MACH_RCV_TIMED_OUT:
                return

            case MACH_RCV_TOO_LARGE:
                continue

            default:
                fail(HelperFailure("Receive Mach surface request. \(String(cString: mach_error_string(result)))"))
            }
        }
    }

    private func reply(to destination: mach_port_t) {
        guard let surface = frames.surface else {
            fail(HelperFailure("No IOSurface for Mach request"))
        }

        let sendPort = IOSurfaceCreateMachPort(surface)
        guard sendPort != MACH_PORT_NULL else {
            fail(HelperFailure("Could not create IOSurface Mach port"))
        }

        defer { mach_port_deallocate(mach_task_self_, sendPort) }

        let size = mach_msg_size_t(MemoryLayout<Reply>.size)
        var reply: Reply = (mach_msg_header_t(), mach_msg_body_t(), mach_msg_port_descriptor_t())
        reply.header.msgh_bits = MACH_MSGH_BITS_COMPLEX | mach_msg_bits_t(MACH_MSG_TYPE_MOVE_SEND_ONCE)
        reply.header.msgh_size = size
        reply.header.msgh_remote_port = destination
        reply.body.msgh_descriptor_count = 1
        reply.port.name = sendPort
        reply.port.disposition = mach_msg_type_name_t(MACH_MSG_TYPE_COPY_SEND)
        reply.port.type = mach_msg_descriptor_type_t(MACH_MSG_PORT_DESCRIPTOR)
        let result = withUnsafeMutableBytes(of: &reply) { bytes in
            mach_msg(bytes.baseAddress?.assumingMemoryBound(to: mach_msg_header_t.self), MACH_SEND_MSG | MACH_SEND_TIMEOUT, size, 0, 0, 0, 0)
        }
        if result != MACH_MSG_SUCCESS {
            mach_port_deallocate(mach_task_self_, destination)
            let reason = "Send Mach surface reply. \(String(cString: mach_error_string(result)))"
            guard result == MACH_SEND_INVALID_DEST || result == MACH_SEND_TIMED_OUT else { fail(HelperFailure(reason)) }

            writeDiagnostic(reason)
        }
    }
}
