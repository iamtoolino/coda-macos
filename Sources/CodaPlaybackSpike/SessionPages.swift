import Foundation

/// Pages read in this session, by id. Concurrent readers of one page share its request.
@MainActor
final class SessionPages<Page: Sendable> {
  private var pages: [String: Page] = [:]
  private var requests: [String: (token: UUID, task: Task<Page?, Never>)] = [:]

  private var reads = 0
  private var latest: [String: Int] = [:]

  subscript(id: String) -> Page? { pages[id] }
  var all: some Collection<Page> { pages.values }

  /// The remembered page, else the server's; nil when it can't be read.
  func page(_ id: String, read: @escaping @Sendable () async throws -> Page) async -> Page? {
    if let page = pages[id] { return page }
    if let pending = requests[id] { return await pending.task.value }
    let token = UUID()
    let task = Task { try? await read() }
    requests[id] = (token, task)
    let page = await task.value
    // Forgetting a page while it loads discards the request without remembering its answer.
    if requests[id]?.token == token {
      requests[id] = nil
      if let page { pages[id] = page }
    }
    return page
  }

  /// Numbers a read that asks the server even though a page is remembered.
  func nextRead() -> Int {
    reads += 1
    return reads
  }

  /// False when a read that began later has answered already.
  func remember(_ page: Page, id: String, read: Int) -> Bool {
    guard read > latest[id] ?? 0 else { return false }
    latest[id] = read
    pages[id] = page
    return true
  }

  func forget(_ id: String) {
    pages[id] = nil
    requests[id] = nil
  }

  func forgetAll() {
    pages.removeAll()
    requests.removeAll()
  }
}
