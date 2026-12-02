import mwmbarCore

extension InterfaceKind {
  var label: String {
    switch self {
    case .ethernet: return "Ethernet"
    case .wifi: return "Wi-Fi"
    case .bridge: return "Bridge"
    case .vpn: return "VPN"
    case .loopback: return "Loopback"
    case .other: return "Other"
    }
  }

  var icon: String {
    switch self {
    case .ethernet: return "cable.connector"
    case .wifi: return "wifi"
    case .bridge: return "point.3.filled.connected.trianglepath.dotted"
    case .vpn: return "lock.shield.fill"
    case .loopback: return "arrow.triangle.2.circlepath"
    case .other: return "questionmark.circle"
    }
  }
}

extension LinkKind {
  var icon: String {
    switch self {
    case .wifi: return "wifi"
    case .wired: return "cable.connector"
    case .vpn: return "lock.shield.fill"
    case .unknown: return "network.slash"
    }
  }
}
