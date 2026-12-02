import AppKit
import SwiftUI
import mwmbarCore

// kept as classic ObservableObject (not @Observable) so @StateObject works
// under the CommandLineTools SDK, which ships without the SwiftUIMacros
// plugin that @Observable / @State would need.
@MainActor
private final class SshSweepModel: ObservableObject {
  @Published var cidr = ""
  @Published var results: [SshBannerResult] = []
  @Published var isSweeping = false
  @Published var hasSwept = false
}

/// one shot ssh banner probe over a subnet, kept entirely separate from
/// the live mdns/arp lan list: a banner match is often the only thing
/// known about that ip, and mixing it into real mdns/arp identities made
/// the list unreadable.
struct SshSweepSheet: View {
  let interface: InterfaceInfo
  let onSweep: (String) async -> [SshBannerResult]

  @StateObject private var model = SshSweepModel()
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    VStack(spacing: 10) {
      header
      HStack(spacing: 8) {
        TextField("subnet, e.g. 192.168.1.0/24", text: $model.cidr)
          .textFieldStyle(.roundedBorder)
        Button(model.isSweeping ? "Sweeping..." : "Sweep") { runSweep() }
          .disabled(model.isSweeping || model.cidr.isEmpty)
      }
      content
    }
    .padding(14)
    .frame(width: 420, height: 380)
    .onAppear {
      if model.cidr.isEmpty, let ip = interface.ipv4, let prefix = interface.prefixLength {
        model.cidr = "\(ip)/\(prefix)"
      }
    }
  }

  private var header: some View {
    HStack {
      Text("SSH Sweep - \(interface.name)")
        .font(.system(size: 13, weight: .semibold))
      Spacer()
      Button("Done") { dismiss() }
    }
  }

  @ViewBuilder
  private var content: some View {
    if model.isSweeping {
      Spacer()
      ProgressView("Sweeping \(model.cidr)...")
      Spacer()
    } else if !model.hasSwept {
      Spacer()
    } else if model.results.isEmpty {
      Spacer()
      Text("No ssh banners found on \(model.cidr).")
        .font(.system(size: 12))
        .foregroundStyle(.secondary)
      Spacer()
    } else {
      ScrollView {
        LazyVStack(spacing: 0) {
          ForEach(model.results, id: \.ip) { result in
            SshBannerRow(result: result)
          }
        }
      }
      .background(Color(nsColor: .controlBackgroundColor).opacity(0.4))
      .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
  }

  private func runSweep() {
    model.isSweeping = true
    let cidr = model.cidr
    Task {
      let sorted = await onSweep(cidr).sorted { ipOrder($0.ip) < ipOrder($1.ip) }
      model.results = sorted
      model.hasSwept = true
      model.isSweeping = false
    }
  }

  private func ipOrder(_ ip: String) -> UInt32 {
    let parts = ip.split(separator: ".").compactMap { UInt32($0) }
    guard parts.count == 4 else { return 0 }
    return (parts[0] << 24) | (parts[1] << 16) | (parts[2] << 8) | parts[3]
  }
}

@MainActor
private final class SshHoverFlag: ObservableObject {
  @Published var value = false
}

@MainActor
private final class SshCopiedFlag: ObservableObject {
  @Published var value = false
  private var task: Task<Void, Never>?

  func flash() {
    task?.cancel()
    value = true
    task = Task { [weak self] in
      try? await Task.sleep(for: .seconds(1.5))
      if Task.isCancelled { return }
      self?.value = false
    }
  }
}

private struct SshBannerRow: View {
  let result: SshBannerResult
  @StateObject private var hover = SshHoverFlag()
  @StateObject private var copied = SshCopiedFlag()

  var body: some View {
    Button {
      let pb = NSPasteboard.general
      pb.clearContents()
      pb.setString(result.ip, forType: .string)
      copied.flash()
    } label: {
      HStack(spacing: 10) {
        Text(copied.value ? "copied" : result.ip)
          .font(.system(size: 12, design: .monospaced))
          .foregroundStyle(copied.value ? .green : .primary)
          .frame(width: 120, alignment: .leading)
        Text(result.banner)
          .font(.system(size: 11, design: .monospaced))
          .foregroundStyle(.secondary)
          .lineLimit(1).truncationMode(.tail)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
      .frame(height: 32)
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
