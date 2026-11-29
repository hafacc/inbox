import Foundation
import Network

/// a web page the test serves itself on this machine's loopback address, so Safari can open one
/// without the network.
final class LocalPage: Sendable {
  /// the page's address.
  let url: URL
  private let listener: NWListener

  /// serve `html` for every request, at a free port, until ``stop()``; returns once it listens.
  init(html: String) async throws {
    let parameters = NWParameters.tcp
    parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
    let listener = try NWListener(using: parameters)
    let queue = DispatchQueue(label: "LocalPage")
    let body = Data(html.utf8)
    let head =
      "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\n"
      + "Content-Length: \(body.count)\r\nConnection: close\r\n\r\n"
    listener.newConnectionHandler = { connection in
      connection.start(queue: queue)
      connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { _, _, _, _ in
        connection.send(
          content: Data(head.utf8) + body,
          completion: .contentProcessed { _ in connection.cancel() })
      }
    }
    let port: NWEndpoint.Port = try await withCheckedThrowingContinuation { continuation in
      listener.stateUpdateHandler = { state in
        switch state {
        case .ready:
          listener.stateUpdateHandler = nil
          continuation.resume(returning: listener.port ?? .any)
        case .failed(let error):
          listener.stateUpdateHandler = nil
          continuation.resume(throwing: error)
        default:
          break
        }
      }
      listener.start(queue: queue)
    }
    self.listener = listener
    url = URL(string: "http://127.0.0.1:\(port.rawValue)/")!
  }

  /// stop serving the page.
  func stop() {
    listener.cancel()
  }
}
