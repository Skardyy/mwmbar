import AppKit
import SwiftUI
import mwmbarCore

/// both LanRow and InterfaceRow lock to this so the list does not jump
/// height depending on whether a row's optional second line is present.
let networkRowHeight: CGFloat = 40

func copyToClipboard(_ value: String) {
  let pb = NSPasteboard.general
  pb.clearContents()
  pb.setString(value, forType: .string)
}

struct LanRow: View {
  let device: LanDevice
  let kind: InterfaceKind?
  @StateObject private var hover = HoverFlag()
  @StateObject private var copied = CopiedFlag()

  // mdns names are the device's own real hostname; arp entries only ever
  // have a mac vendor guess, so the label makes that distinction explicit
  // rather than let an oui guess read as confidently as a real hostname.
  private var sourceBadge: some View {
    let label = device.source == .mdns ? "mDNS" : "OUI"
    let tint: Color = device.source == .mdns ? .orange : .secondary
    return Text(label)
      .font(.system(size: 8, weight: .bold))
      .foregroundStyle(tint)
      .padding(.horizontal, 5)
      .padding(.vertical, 2)
      .background(Capsule().fill(tint.opacity(0.15)))
  }

  var body: some View {
    Button {
      copyToClipboard(device.ip)
      copied.flash()
    } label: {
      HStack(spacing: 10) {
        HStack(spacing: 6) {
          Image(systemName: (kind ?? .other).icon)
            .font(.system(size: 10))
            .foregroundStyle(.secondary)
            .frame(width: 12)
          Text(device.interfaceName ?? "-")
            .font(.system(size: 12, design: .monospaced))
            .lineLimit(1)
        }
        .frame(width: 70, alignment: .leading)
        Text(copied.value ? "copied" : device.ip)
          .font(.system(size: 12, design: .monospaced))
          .foregroundStyle(copied.value ? .green : .primary)
          .frame(width: 120, alignment: .leading)
        VStack(alignment: .leading, spacing: 1) {
          Text(device.hostname ?? "-")
            .font(.system(size: 12))
            .lineLimit(1).truncationMode(.middle)
            .foregroundStyle(device.hostname != nil ? .primary : .secondary)
          if !device.services.isEmpty {
            Text(device.services.joined(separator: ", "))
              .font(.system(size: 10))
              .foregroundStyle(.secondary)
              .lineLimit(1).truncationMode(.tail)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        sourceBadge
      }
      .frame(height: networkRowHeight)
      .padding(.horizontal, 8)
      .background(
        RoundedRectangle(cornerRadius: 6, style: .continuous)
          .fill(hover.value ? Color.primary.opacity(0.08) : .clear)
      )
    }
    .buttonStyle(.plain)
    .onHover { hover.value = $0 }
  }
}

struct InterfaceRow: View {
  let iface: InterfaceInfo
  let isDefault: Bool
  let onSweep: (() -> Void)?
  @StateObject private var hover = HoverFlag()
  @StateObject private var copied = CopiedFlag()

  // "active" means carrying a real ip, not merely IFF_UP|IFF_RUNNING: a
  // bridge or virtual interface sits up+running at all times whether or
  // not anything is actually plugged into it.
  private var statusColor: Color {
    switch statusLabel {
    case "active": return .green
    case "no ip": return .orange
    case "up": return .orange
    default: return .secondary
    }
  }

  private var statusLabel: String {
    if iface.isLoopback { return "loopback" }
    if iface.isUp && iface.isRunning && iface.ipv4 != nil { return "active" }
    if iface.isUp && iface.isRunning { return "no ip" }
    if iface.isUp { return "up" }
    return "down"
  }

  var body: some View {
    Button {
      guard let ip = iface.ipv4 else { return }
      copyToClipboard(ip)
      copied.flash()
    } label: {
      HStack(spacing: 10) {
        Image(systemName: iface.kind.icon)
          .font(.system(size: 12))
          .foregroundStyle(statusColor)
          .frame(width: 16)
          .help(iface.kind.label)
        Text(iface.name)
          .font(.system(size: 12, weight: .medium, design: .monospaced))
          .frame(width: 80, alignment: .leading)
        VStack(alignment: .leading, spacing: 1) {
          Text(copied.value ? "copied" : (iface.ipv4 ?? "-"))
            .font(.system(size: 12, design: .monospaced))
            .foregroundStyle(copied.value ? .green : (iface.ipv4 != nil ? .primary : .secondary))
          if let mac = iface.mac {
            Text(mac)
              .font(.system(size: 10, design: .monospaced))
              .foregroundStyle(.secondary)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        if isDefault {
          Text("DEFAULT")
            .font(.system(size: 9, weight: .heavy))
            .foregroundStyle(.green)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(Capsule().fill(Color.green.opacity(0.15)))
        }
        Text(statusLabel)
          .font(.system(size: 10, weight: .semibold))
          .foregroundStyle(statusColor)
      }
      .frame(height: networkRowHeight)
      .padding(.horizontal, 8)
      .background(
        RoundedRectangle(cornerRadius: 6, style: .continuous)
          .fill(hover.value ? Color.primary.opacity(0.08) : .clear)
      )
    }
    .buttonStyle(.plain)
    .disabled(iface.ipv4 == nil)
    .onHover { hover.value = $0 }
    .contextMenu {
      if let onSweep {
        Button("SSH Sweep...", action: onSweep)
      }
    }
  }
}

struct PortRow: View {
  let port: PortInfo
  let onKill: (pid_t, Bool) -> Void
  @StateObject private var hover = HoverFlag()
  @StateObject private var copied = CopiedFlag()

  private var secondLine: String {
    guard let folder = port.folder, folder != "/" else { return "pid \(port.pid)" }
    return "pid \(port.pid)  -  \(folder)"
  }

  var body: some View {
    Button {
      copyToClipboard(String(port.port))
      copied.flash()
    } label: {
      HStack(spacing: 10) {
        Text(port.proto.rawValue)
          .font(.system(size: 9, weight: .bold))
          .foregroundStyle(port.proto == .tcp ? .blue : .purple)
          .frame(width: 32, alignment: .leading)
        Text(copied.value ? "copied" : String(port.port))
          .font(.system(size: 12, weight: .medium, design: .monospaced))
          .foregroundStyle(copied.value ? .green : .primary)
          .frame(width: 60, alignment: .leading)
        VStack(alignment: .leading, spacing: 1) {
          Text(port.command)
            .font(.system(size: 12))
            .lineLimit(1).truncationMode(.tail)
          Text(secondLine)
            .font(.system(size: 10, design: .monospaced))
            .foregroundStyle(.secondary)
            .lineLimit(1).truncationMode(.tail)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        if let age = port.age {
          Text(age)
            .font(.system(size: 10))
            .foregroundStyle(.secondary)
            .frame(width: 60, alignment: .trailing)
        }
      }
      .frame(height: networkRowHeight)
      .padding(.horizontal, 8)
      .background(
        RoundedRectangle(cornerRadius: 6, style: .continuous)
          .fill(hover.value ? Color.primary.opacity(0.08) : .clear)
      )
    }
    .buttonStyle(.plain)
    .onHover { hover.value = $0 }
    .contextMenu {
      Button("Terminate (SIGTERM)") { onKill(port.pid, false) }
      Button("Force Kill (SIGKILL)", role: .destructive) { onKill(port.pid, true) }
    }
  }
}
