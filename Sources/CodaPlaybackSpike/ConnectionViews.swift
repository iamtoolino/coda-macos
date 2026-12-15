import SwiftUI

/// The window without a connection: no toolbar items, search, queue or controls (BP-UI-14).
struct ConnectionView: View {
  @EnvironmentObject private var session: AppSession

  var body: some View {
    Group {
      if session.isConnectingWithSavedLogin {
        LibraryLoadingView(label: "Connecting…")
      } else if session.isRetryingSavedLogin {
        CantConnectView()
      } else {
        SignInView()
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    // An empty toolbar keeps the title bar as high as the library's, so the window's buttons don't jump.
    .toolbar {
      ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1).accessibilityHidden(true) }
        .sharedBackgroundVisibility(.hidden)
    }
  }
}

private struct CantConnectView: View {
  @EnvironmentObject private var session: AppSession

  var body: some View {
    ContentUnavailableView {
      Label("Can't Connect to Server", systemImage: "wifi.exclamationmark")
    } description: {
      Text("Coda keeps trying and connects once the server answers.")
    } actions: {
      Button("Try Again", action: tryAgain)
      Button("Edit Login…") { session.stopRetryingConnection() }
    }
    .focusedSceneValue(\.codaRefreshAction, CodaRefreshAction(perform: tryAgain))
  }

  private func tryAgain() {
    Task { await session.connect() }
  }
}

private struct SignInView: View {
  private static let emptyAddress = "https://"

  @EnvironmentObject private var session: AppSession
  @Environment(ThemeModel.self) private var theme
  @State private var serverURL = Self.emptyAddress
  @State private var username = ""
  @State private var password = ""
  @State private var loadedSavedLogin = false
  @FocusState private var focusedField: Field?

  private enum Field: Hashable {
    case server
    case username
    case password
  }

  var body: some View {
    let isConnecting = session.connectionState == .connecting
    ScrollView {
      VStack(spacing: 0) {
        VStack(spacing: 10) {
          Image(nsImage: NSApp.applicationIconImage)
            .resizable()
            .frame(width: 96, height: 96)
            .accessibilityHidden(true)
          Text("Welcome to Coda")
            .font(.title.weight(.semibold))
            .accessibilityAddTraits(.isHeader)
        }
        // As high as its rows, so the icon, the form and the button stand together in the middle of the window.
        Form {
          Section {
            TextField("Server Address", text: edited($serverURL), prompt: Text("https://music.example.com"))
              .focused($focusedField, equals: .server)
            TextField("Username", text: edited($username))
              .focused($focusedField, equals: .username)
            SecureField("Password", text: edited($password))
              .focused($focusedField, equals: .password)
          } footer: {
            problem
          }
          .onSubmit { if let firstEmptyField { focusedField = firstEmptyField } else { signIn() } }
          .disabled(isConnecting)
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .scrollDisabled(true)
        .fixedSize(horizontal: false, vertical: true)
        Button(action: signIn) {
          Text(isConnecting ? "Connecting…" : "Sign In")
            .foregroundStyle(theme.window.onFill)
            .frame(minWidth: 120)
        }
        // The accent instead of the Mac's own, as everywhere in the window (REQ-UI-1).
        .buttonStyle(.borderedProminent)
        .tint(theme.window.fill)
        .controlSize(.large)
        .keyboardShortcut(.defaultAction)
        .disabled(firstEmptyField != nil || isConnecting)
      }
      .frame(width: 460)
      .padding(.vertical, 24)
      .frame(maxWidth: .infinity)
    }
    .scrollBounceBehavior(.basedOnSize)
    .defaultScrollAnchor(.center, for: .alignment)
    .onChange(of: session.connectionState) {
      if case .failed(let message) = session.connectionState { fail(message) }
    }
    .task {
      guard !loadedSavedLogin else { return }
      loadedSavedLogin = true
      // The login last tried, else the saved one.
      var login = session.configuration.map { StoredLogin(configuration: $0) }
      if login == nil { login = await session.savedLogin() }
      // What was typed meanwhile stays.
      if let login, serverURL == Self.emptyAddress, username.isEmpty, password.isEmpty { (serverURL, username, password) = (login.serverURL, login.username, login.password) }
      focusedField = firstEmptyField ?? .server
      // A saved login refused at launch.
      if case .failed(let message) = session.connectionState { fail(message) }
    }
  }

  private func fail(_ message: String) {
    // Where the mistake can be: no answer is about the address, a refusal about the password.
    focusedField = session.isRetryingConnection ? .server : .password
    AccessibilityNotification.Announcement(message).post()
  }

  @ViewBuilder
  private var problem: some View {
    if case .failed(let message) = session.connectionState {
      VStack(alignment: .leading, spacing: 4) {
        Label(message, systemImage: "exclamationmark.triangle.fill")
          .foregroundStyle(.red)
          .fixedSize(horizontal: false, vertical: true)
        // Keeps its place when an edit ends the retries, so the field typed in doesn't move.
        Text("Coda keeps trying and connects once the server answers.")
          .foregroundStyle(.secondary)
          .opacity(session.isRetryingConnection ? 1 : 0)
          .accessibilityHidden(!session.isRetryingConnection)
      }
      .font(.callout)
      .frame(maxWidth: .infinity, alignment: .leading)
      .multilineTextAlignment(.leading)
    }
  }

  private var firstEmptyField: Field? {
    func isEmpty(_ text: String) -> Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    if isEmpty(serverURL) || serverURL == "https://" { return .server }
    if isEmpty(username) { return .username }
    return password.isEmpty ? .password : nil
  }

  /// A change the user makes in a field ends the retries with the failed login (REQ-SRV-5).
  private func edited(_ text: Binding<String>) -> Binding<String> {
    Binding {
      text.wrappedValue
    } set: { newValue in
      if newValue != text.wrappedValue { session.stopRetryingConnection() }
      text.wrappedValue = newValue
    }
  }

  private func signIn() {
    focusedField = nil
    Task { await session.logIn(server: serverURL, username: username, password: password) }
  }
}
