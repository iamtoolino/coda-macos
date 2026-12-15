import SwiftUI

@MainActor
final class QueuePlaylistSaveCoordinator: ObservableObject {
  enum Phase: Equatable {
    case ready
    case saving
    case failed(String)
  }

  @Published var isPresented = false
  @Published var name = ""
  @Published private(set) var phase: Phase = .ready
  @Published private(set) var playlists: [RemotePlaylist] = []

  private let session: AppSession
  private var request: SessionRequestContext?
  private var songIDs: [String] = []
  private var task: Task<Void, Never>?

  init(session: AppSession) {
    self.session = session
  }

  private(set) var summary = ""

  var failureMessage: String? {
    if case .failed(let message) = phase { message } else { nil }
  }

  var trimmedName: String {
    name.trimmingCharacters(in: .whitespacesAndNewlines)
  }

  var conflictingPlaylist: RemotePlaylist? {
    guard !trimmedName.isEmpty else { return nil }
    return playlists.first { isReplaceableMatch($0, name: trimmedName) }
  }

  var canSave: Bool {
    !trimmedName.isEmpty && phase != .saving
  }

  func present(queue: [QueueEntry]) {
    // While the sheet is open, its typed name and a save on its way stay (REQ-QUEUE-1).
    guard !isPresented, !queue.isEmpty, let request = session.sessionRequestContext() else { return }
    task?.cancel()
    self.request = request
    songIDs = queue.map(\.sourceID)
    name = QueueSaveFacts.defaultName(queue)
    summary = QueueSaveFacts.summary(queue)
    playlists = []
    phase = .ready
    isPresented = true
    loadPlaylists()
  }

  /// For the question whether to replace one. Without an answer, saving asks the server again.
  private func loadPlaylists() {
    guard let request else { return }
    task = Task { @MainActor [weak self] in
      let playlists = try? await request.client.playlists()
      guard let self, let playlists, !Task.isCancelled, self.isCurrent(request) else { return }
      self.playlists = playlists
    }
  }

  func dismissFailure() {
    if failureMessage != nil { phase = .ready }
  }

  func save() {
    guard let request, canSave, isCurrent(request) else { return }
    let requestedName = trimmedName
    let requestedSongIDs = songIDs
    let replacedID = conflictingPlaylist?.id
    task?.cancel()
    phase = .saving
    task = Task { @MainActor [weak self] in
      do {
        let currentPlaylists = try await request.client.playlists()
        guard let self, !Task.isCancelled, self.isCurrent(request) else { return }
        let existing = currentPlaylists.first {
          self.isReplaceableMatch($0, name: requestedName)
        }

        if let existing {
          guard existing.id == replacedID else {
            // Not seen before: the sheet asks first.
            self.playlists = currentPlaylists
            self.phase = .ready
            return
          }
          let playlist = try await request.client.playlist(id: existing.id)
          guard !Task.isCancelled, self.isCurrent(request) else { return }
          try await request.client.replacePlaylist(
            id: existing.id,
            existingSongCount: playlist.songs.count,
            songIDs: requestedSongIDs
          )
        } else {
          guard !Task.isCancelled, self.isCurrent(request) else { return }
          try await request.client.createPlaylist(
            name: requestedName,
            songIDs: requestedSongIDs
          )
        }

        guard !Task.isCancelled, self.isCurrent(request) else { return }
        self.session.playlistSaved()
        self.dismiss()
      } catch {
        guard let self, !Task.isCancelled, self.isCurrent(request) else { return }
        self.phase = .failed(error.localizedDescription)
      }
    }
  }

  func sessionDidChange(to activeSessionID: UUID?) {
    guard let request, request.sessionID != activeSessionID else { return }
    dismiss()
  }

  func dismiss() {
    task?.cancel()
    task = nil
    request = nil
    isPresented = false
  }

  private func isCurrent(_ request: SessionRequestContext) -> Bool {
    self.request?.sessionID == request.sessionID && session.isCurrent(request)
  }

  private func isReplaceableMatch(_ playlist: RemotePlaylist, name: String) -> Bool {
    guard
      playlist.name.compare(name, options: .caseInsensitive) == .orderedSame
    else {
      return false
    }
    guard let owner = playlist.owner, let request else { return true }
    return owner.caseInsensitiveCompare(request.client.configuration.username) == .orderedSame
  }
}

struct QueuePlaylistSaveSheet: View {
  @EnvironmentObject private var saver: QueuePlaylistSaveCoordinator
  @Environment(ThemeModel.self) private var theme
  @State private var selection: TextSelection?
  @FocusState private var nameIsFocused: Bool

  var body: some View {
    let isSaving = saver.phase == .saving
    Form {
      Section {
        TextField("Name", text: $saver.name, selection: $selection)
          .focused($nameIsFocused)
          .disabled(isSaving)
      } header: {
        VStack(alignment: .leading, spacing: 2) {
          Text("Save Queue as Playlist")
            .font(.headline)
          Text(saver.summary)
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
      } footer: {
        // Keeps its place, so typing a name doesn't move the sheet.
        Text(replaceQuestion ?? " ")
          .font(.callout)
          .foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
    .formStyle(.grouped)
    .scrollDisabled(true)
    .frame(width: 440)
    .fixedSize(horizontal: false, vertical: true)
    .toolbar {
      ToolbarItem(placement: .cancellationAction) {
        Button("Cancel", action: saver.dismiss).disabled(isSaving)
      }
      ToolbarItem(placement: .confirmationAction) {
        Button(saver.conflictingPlaylist == nil ? "Save" : "Replace", action: saver.save)
          .disabled(!saver.canSave)
      }
    }
    .tint(theme.window.fill)
    .interactiveDismissDisabled(isSaving)
    .defaultFocus($nameIsFocused, true)
    .onAppear { selection = TextSelection(range: saver.name.startIndex..<saver.name.endIndex) }
    .alert(
      "Couldn't Save Playlist",
      isPresented: Binding(get: { saver.failureMessage != nil }, set: { if !$0 { saver.dismissFailure() } }),
      presenting: saver.failureMessage
    ) { _ in
      Button("OK", role: .cancel) {}
      Button("Try Again", action: saver.save)
    } message: {
      Text($0)
    }
  }

  private var replaceQuestion: String? {
    saver.conflictingPlaylist.map {
      "“\($0.name)” already exists. Replace its \(countLabel($0.songCount ?? 0, "song"))?"
    }
  }
}

/// The sheet's words.
enum QueueSaveFacts {
  /// "Omega", "Omega, Amaranthe", "Omega + 2 more"; without albums "Queue 2026-12-01".
  static func defaultName(_ queue: [QueueEntry], today: Date = Date()) -> String {
    let albums = albums(queue)
    switch albums.count {
    case 0: return "Queue \(today.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day()))"
    case 1...2: return albums.joined(separator: ", ")
    default: return "\(albums[0]) + \(albums.count - 1) more"
    }
  }

  /// "2 albums, 26 songs, 2h 0m".
  static func summary(_ queue: [QueueEntry]) -> String {
    let count = albums(queue).count
    return [
      count > 0 ? countLabel(count, "album") : nil, countLabel(queue.count, "song"),
      formatCollectionDuration(queue.reduce(0) { $0 + $1.durationSeconds }).nonEmpty,
    ].compactMap { $0 }.joined(separator: ", ")
  }

  /// The names of the albums in the queue's order, each album once.
  private static func albums(_ queue: [QueueEntry]) -> [String] {
    var known: Set<String> = []
    var names: [String] = []
    for entry in queue {
      guard let name = entry.album.nonEmpty else { continue }
      if known.insert(entry.albumID?.nonEmpty ?? name).inserted { names.append(name) }
    }
    return names
  }
}
