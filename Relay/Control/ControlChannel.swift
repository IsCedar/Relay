import Foundation

final class ControlChannel: Sendable {
    private let queue = DispatchQueue(label: "local.relay.control")
    let socket: Int32
    let device: String

    init(socket: Int32, device: String) throws {
        self.device = device
        self.socket = socket
        var enabled: Int32 = 1
        var timeout = timeval(tv_sec: 1, tv_usec: 0)
        guard setsockopt(socket, SOL_SOCKET, SO_NOSIGPIPE, &enabled, 4) == 0,
              setsockopt(socket, IPPROTO_TCP, TCP_NODELAY, &enabled, 4) == 0,
              setsockopt(socket, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size)) == 0 else {
            throw Bridge.Failure(String(localized: "Couldn't set up the control connection."))
        }
    }

    deinit { close(socket) }

    func stop() { shutdown(socket, SHUT_RDWR) }

    func send(_ packet: Data) {
        queue.async { [self] in
            packet.withUnsafeBytes { bytes in
                var offset = 0
                while offset < bytes.count {
                    let count = Darwin.send(socket, bytes.baseAddress!.advanced(by: offset), bytes.count - offset, 0)
                    if count < 0 && errno == EINTR { continue }
                    guard count > 0 else { stop(); return }
                    offset += count
                }
            }
        }
    }
}
