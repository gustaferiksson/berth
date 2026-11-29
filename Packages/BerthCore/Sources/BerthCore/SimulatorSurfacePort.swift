import Darwin
import IOSurface

public enum SimulatorSurfacePort {
    public typealias Request = (header: mach_msg_header_t, trailer: mach_msg_trailer_t)
    public typealias Reply = (header: mach_msg_header_t, body: mach_msg_body_t, port: mach_msg_port_descriptor_t)
    private typealias BootstrapLookup = @convention(c) (mach_port_t, UnsafePointer<CChar>, UnsafeMutablePointer<mach_port_t>) -> kern_return_t

    public static func releaseReceiveRight(_ port: mach_port_t) {
        mach_port_mod_refs(mach_task_self_, port, MACH_PORT_RIGHT_RECEIVE, -1)
    }

    public static func lookup(service: String) throws -> IOSurface {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "bootstrap_look_up") else {
            throw SimulatorError("The helper’s Mach service lookup is unavailable")
        }

        var bootstrap = mach_port_t()
        guard task_get_special_port(mach_task_self_, TASK_BOOTSTRAP_PORT, &bootstrap) == KERN_SUCCESS else {
            throw SimulatorError("The helper’s Mach bootstrap port is unavailable")
        }

        defer { mach_port_deallocate(mach_task_self_, bootstrap) }

        let lookup = unsafeBitCast(symbol, to: BootstrapLookup.self)
        var server = mach_port_t()
        let status = service.withCString { lookup(bootstrap, $0, &server) }
        guard status == KERN_SUCCESS, server != MACH_PORT_NULL else {
            throw SimulatorError("The helper’s Mach service lookup failed with status \(status)")
        }

        defer { mach_port_deallocate(mach_task_self_, server) }

        var receiver = mach_port_t()
        guard mach_port_allocate(mach_task_self_, MACH_PORT_RIGHT_RECEIVE, &receiver) == KERN_SUCCESS else {
            throw SimulatorError("Could not allocate a Mach reply port for the helper")
        }

        defer { releaseReceiveRight(receiver) }

        var request = mach_msg_header_t()
        request.msgh_bits = mach_msg_bits_t(MACH_MSG_TYPE_COPY_SEND) | (mach_msg_bits_t(MACH_MSG_TYPE_MAKE_SEND_ONCE) << 8)
        let requestSize = mach_msg_size_t(MemoryLayout<mach_msg_header_t>.size)
        request.msgh_size = requestSize
        request.msgh_remote_port = server
        request.msgh_local_port = receiver
        let sent = mach_msg(&request, MACH_SEND_MSG | MACH_SEND_TIMEOUT, requestSize, 0, 0, 1000, 0)
        guard sent == MACH_MSG_SUCCESS else {
            throw SimulatorError("Could not request the helper’s IOSurface (\(String(cString: mach_error_string(sent))))")
        }

        var message = (reply: Reply(mach_msg_header_t(), mach_msg_body_t(), mach_msg_port_descriptor_t()), trailer: mach_msg_trailer_t())
        return try withUnsafeMutableBytes(of: &message) { bytes in
            let header = bytes.baseAddress?.assumingMemoryBound(to: mach_msg_header_t.self)
            let received = mach_msg(header, MACH_RCV_MSG | MACH_RCV_TIMEOUT, 0, mach_msg_size_t(bytes.count), receiver, 1000, 0)
            guard received == MACH_MSG_SUCCESS, let header else {
                throw SimulatorError("Could not receive the helper’s IOSurface (\(String(cString: mach_error_string(received))))")
            }

            defer { mach_msg_destroy(header) }

            guard header.pointee.msgh_size == MemoryLayout<Reply>.size,
                  header.pointee.msgh_bits & MACH_MSGH_BITS_COMPLEX != 0,
                  let reply = bytes.baseAddress?.assumingMemoryBound(to: Reply.self).pointee,
                  reply.body.msgh_descriptor_count == 1,
                  reply.port.type == mach_msg_descriptor_type_t(MACH_MSG_PORT_DESCRIPTOR),
                  reply.port.disposition == mach_msg_type_name_t(MACH_MSG_TYPE_MOVE_SEND),
                  reply.port.name != MACH_PORT_NULL,
                  let surface = IOSurfaceLookupFromMachPort(reply.port.name) else {
                throw SimulatorError("The helper returned an invalid IOSurface reply")
            }

            return surface
        }
    }
}
