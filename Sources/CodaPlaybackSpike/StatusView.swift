import AppKit
import SwiftUI

struct CodaStatusView: View {
  @EnvironmentObject private var session: AppSession
  @EnvironmentObject private var player: PlayerController

  @State private var asksToSignOut = false

  private let build = BuildIdentity.current

  var body: some View {
    Form {
      Section("Connection") {
        LabeledContent("Status") {
          HStack(spacing: 6) {
            Circle()
              .fill(connectionColor)
              .frame(width: 8, height: 8)
              .accessibilityHidden(true)
            Text(connectionTitle)
          }
        }
        if case .failed(let message) = session.connectionState {
          LabeledContent("Reason", value: message)
        }
        if let configuration = session.configuration {
          LabeledContent("Server", value: configuration.serverURL.absoluteString)
          LabeledContent("Account", value: configuration.username)
        }
        if let details = session.serverDetails {
          LabeledContent(
            "Server version", value: [details.software, details.version].compactMap { $0 }.joined(separator: " "))
        }
      }
      playbackSection
      Section {
        LabeledContent("Version", value: "\(build.version) (\(build.bundleBuild))")
        LabeledContent("Source", value: build.describe)
        LabeledContent("Commit") { Text(build.commit).monospaced() }
        LabeledContent("Configuration", value: build.configuration)
        LabeledContent("Built", value: build.date)
      } header: {
        Text("Build")
      } footer: {
        HStack {
          // Also while the server doesn't answer: else every launch would try its login again.
          if session.configuration != nil {
            Button("Sign Out…") { asksToSignOut = true }
          }
          Spacer()
          Button("Copy Diagnostics", action: copyDiagnostics)
          Button("Reconnect") { Task { await session.connect() } }
            // A refused or changed login is the form's to send.
            .disabled(
              !(session.hasEstablishedConnection || session.isRetryingConnection) || session.isSigningOut)
        }
        .padding(.top, 8)
      }
    }
    .formStyle(.grouped)
    .textSelection(.enabled)
    .frame(width: 480)
    .frame(minHeight: 320, idealHeight: 640)
    .confirmationDialog("Sign out of this server?", isPresented: $asksToSignOut) {
      Button("Sign Out", role: .destructive) {
        Task {
          player.clear()
          await session.signOut()
        }
      }
    } message: {
      Text("Playback stops, the queue is cleared, and Coda forgets the login.")
    }
  }

  // In-memory playback readout. No listening history is written or copied.
  private var playbackSection: some View {
    let decision = ReplayGainPolicy.decision(
      enabled: player.replayGainEnabled, context: player.currentAlbumSequence,
      metadata: player.currentEntry?.replayGain
    )
    return Section("Playback") {
      LabeledContent("Now", value: player.currentEntry?.title ?? "Nothing")
      LabeledContent("Engine", value: player.playbackEngineName)
      if player.currentEntry != nil, player.replayGainEnabled {
        LabeledContent("ReplayGain", value: decision.source.rawValue)
        LabeledContent("Requested gain", value: gainLabel(decision.requestedGainDb))
        LabeledContent("Gain sent to engine", value: gainLabel(player.currentReplayGainDb))
        LabeledContent("Clipping prevention", value: clippingLabel(decision))
      } else {
        LabeledContent("ReplayGain", value: player.replayGainEnabled ? "Nothing queued" : "Off")
      }
    }
  }

  private func gainLabel(_ value: Double) -> String {
    String(format: "%+.2f dB", value)
  }

  private func clippingLabel(_ decision: ReplayGainDecision) -> String {
    if decision.source == .off { return "Inactive" }
    if decision.source == .fallback { return "No peak metadata · fixed fallback" }
    guard let peak = decision.peak, peak.isFinite, peak > 0 else {
      return "No usable peak metadata"
    }
    return decision.isPeakLimited ? "Gain reduced to avoid clipping" : "No reduction needed"
  }

  private var connectionTitle: String {
    switch session.connectionState {
    case .disconnected: "Disconnected"
    case .connecting: "Connecting…"
    case .connected: "Connected"
    case .failed: "Can't connect"
    }
  }

  private var connectionColor: Color {
    switch session.connectionState {
    case .connected: .green
    case .connecting: .orange
    case .disconnected, .failed: .red
    }
  }

  private func copyDiagnostics() {
    let hasServerConfiguration = session.configuration != nil ? "yes" : "no"
    let serverSoftware = session.serverDetails?.software ?? "unknown"
    let serverVersion = session.serverDetails?.version ?? "unknown"
    let diagnostics = """
      Coda \(build.version) (\(build.bundleBuild))
      Source: \(build.describe)
      Commit: \(build.commit)
      Configuration: \(build.configuration)
      Connection: \(connectionTitle)
      Server configured: \(hasServerConfiguration)
      Server software: \(serverSoftware) \(serverVersion)
      Client: Coda on Mac
      Playback engine: \(player.playbackEngineName)
      """
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(diagnostics, forType: .string)
  }
}

private struct BuildIdentity {
  let version: String
  let bundleBuild: String
  let commit: String
  let describe: String
  let configuration: String
  let date: String

  static let current = BuildIdentity(bundle: .main)

  init(bundle: Bundle) {
    version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    bundleBuild = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
    commit = bundle.object(forInfoDictionaryKey: "CodaGitCommit") as? String ?? "Development"
    describe = bundle.object(forInfoDictionaryKey: "CodaGitDescribe") as? String ?? commit
    configuration =
      (bundle.object(forInfoDictionaryKey: "CodaBuildConfiguration") as? String)?.capitalized
      ?? "Development"
    date = bundle.object(forInfoDictionaryKey: "CodaBuildDate") as? String ?? "Unknown"
  }
}

struct CodaStatusCommands: Commands {
  @Environment(\.openWindow) private var openWindow

  var body: some Commands {
    CommandGroup(replacing: .appInfo) {
      Button("About Coda") {
        openWindow(id: "coda-status")
      }
    }
  }
}
