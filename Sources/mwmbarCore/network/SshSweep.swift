import Foundation
import Network

public struct SshBannerResult: Sendable {
  public let ip: String
  public let banner: String
}

enum SshSweep {
  // a mistyped huge subnet (e.g. a /8 typed by hand) should not launch
  // tens of thousands of connections at once.
  static let maxHosts = 1024

  // "192.168.1.0/24" -> every host address in that range, skipping the
  // network and broadcast addresses.
  static func hostAddresses(cidr: String) -> [String]? {
    let parts = cidr.split(separator: "/")
    guard parts.count == 2, let prefix = Int(parts[1]), (0...32).contains(prefix) else {
      return nil
    }
    let octets = parts[0].split(separator: ".").compactMap { UInt32($0) }
    guard octets.count == 4, octets.allSatisfy({ $0 <= 255 }) else { return nil }
    let base = (octets[0] << 24) | (octets[1] << 16) | (octets[2] << 8) | octets[3]
    let hostBits = 32 - prefix
    guard hostBits > 0 else { return [addressString(base)] }
    guard hostBits <= 24 else { return nil }
    let network = base & (~UInt32(0) << hostBits)
    let broadcast = network | ((1 << hostBits) - 1)
    var addrs: [String] = []
    var ip = network + 1
    while ip < broadcast, addrs.count < maxHosts {
      addrs.append(addressString(ip))
      ip += 1
    }
    return addrs
  }

  private static func addressString(_ value: UInt32) -> String {
    [(value >> 24) & 0xFF, (value >> 16) & 0xFF, (value >> 8) & 0xFF, value & 0xFF]
      .map(String.init).joined(separator: ".")
  }

  // raw connect to port 22 and read whatever the server sends first - the
  // ssh protocol requires the server to send its identification string
  // before any key exchange or auth, so this needs neither.
  static func grabBanner(ip: String, timeout: TimeInterval) async -> String? {
    let conn = NWConnection(host: NWEndpoint.Host(ip), port: 22, using: .tcp)
    let box = ResumeOnceBox(connection: conn)
    return await withCheckedContinuation { continuation in
      box.setContinuation(continuation)
      conn.stateUpdateHandler = { [box] state in
        switch state {
        case .ready:
          conn.receive(minimumIncompleteLength: 1, maximumLength: 256) { data, _, _, _ in
            guard let data, let text = String(data: data, encoding: .utf8) else {
              box.finish(nil)
              return
            }
            let line = text.split(separator: "\n", maxSplits: 1).first.map(String.init) ?? text
            box.finish(line.trimmingCharacters(in: .whitespacesAndNewlines))
          }
        case .failed, .cancelled:
          box.finish(nil)
        default:
          break
        }
      }
      conn.start(queue: .global(qos: .utility))
      DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout) { [box] in
        box.finish(nil)
      }
    }
  }

  // a plain closure capturing mutable local state cannot satisfy Swift 6's
  // @Sendable requirement for dns_sd/Network.framework callbacks; this box
  // holds that same "resume exactly once" state behind a lock instead.
  private final class ResumeOnceBox: @unchecked Sendable {
    private let lock = NSLock()
    private let connection: NWConnection
    private var continuation: CheckedContinuation<String?, Never>?
    private var resumed = false

    init(connection: NWConnection) {
      self.connection = connection
    }

    func setContinuation(_ continuation: CheckedContinuation<String?, Never>) {
      lock.lock()
      self.continuation = continuation
      lock.unlock()
    }

    func finish(_ value: String?) {
      lock.lock()
      guard !resumed, let continuation else {
        lock.unlock()
        return
      }
      resumed = true
      self.continuation = nil
      lock.unlock()
      connection.cancel()
      continuation.resume(returning: value)
    }
  }

  static func sweep(cidr: String, timeout: TimeInterval = 1.0) async -> [SshBannerResult] {
    guard let hosts = hostAddresses(cidr: cidr) else { return [] }
    return await withTaskGroup(of: SshBannerResult?.self) { group in
      for ip in hosts {
        group.addTask {
          guard let banner = await grabBanner(ip: ip, timeout: timeout) else { return nil }
          return SshBannerResult(ip: ip, banner: banner)
        }
      }
      var out: [SshBannerResult] = []
      for await result in group {
        if let result { out.append(result) }
      }
      return out
    }
  }
}
