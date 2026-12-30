import SwiftUI
import AuthenticationServices
import CondenserKit

/// 未登录时不预填任何固定域名；取消授权时保留两项输入。
struct LoginView: View {
    @Environment(AuthSession.self) private var session
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
    @State private var draft = LoginDraft(server: "", device: Platform.deviceName)
    @State private var prefilled = false
    @State private var errorMessage: LocalizedStringResource?

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 28) {
                    VStack(spacing: 8) {
                        Image("ShareMark")
                            .resizable()
                            .frame(width: 80, height: 80)
                            .clipShape(RoundedRectangle(cornerRadius: 18))
                            .accessibilityHidden(true)
                        Text(verbatim: "Condenser").font(.largeTitle.bold())
                        Text(.loginTagline)
                            .font(.subheadline)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text(.loginServer).font(.subheadline.weight(.semibold))
                        TextField(text: $draft.server, prompt: Text(verbatim: "https://reader.example")) { Text(.loginServer) }
                            .accessibilityLabel(.loginServer)
                            .textContentType(.URL)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .frame(minHeight: 44)
                        if let error = draft.serverError { warning(error) }
                        Text(.commonDeviceName).font(.subheadline.weight(.semibold))
                        TextField(text: $draft.device) { Text(.commonDeviceName) }
                            .frame(minHeight: 44)
                            .onSubmit { Task { await logIn() } }
                        if let error = draft.deviceError { warning(error) }
                    }
                    .textFieldStyle(.roundedBorder)
                    .disabled(draft.authorizing)

                    VStack(spacing: 12) {
                        if let message = errorMessage ?? session.notice { warning(message) }
                        Button {
                            Task { await logIn() }
                        } label: {
                            HStack {
                                if draft.authorizing { ProgressView() }
                                Text(draft.authorizing ? .loginSigningIn : .loginSignIn)
                            }
                            .frame(maxWidth: .infinity, minHeight: 32)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .disabled(draft.authorizing)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
                .frame(maxWidth: 480)
                .frame(maxWidth: .infinity, minHeight: geometry.size.height)
            }
        }
        .onAppear {
            guard !prefilled else { return }
            prefilled = true
            draft.server = session.serverURL?.absoluteString ?? ""
            draft.device = session.deviceName ?? Platform.deviceName
        }
    }

    private func warning(_ message: LocalizedStringResource) -> some View {
        Label(message, systemImage: "exclamationmark.circle")
            .font(.footnote.weight(.medium))
            .foregroundStyle(.primary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func logIn() async {
        guard let (server, name) = draft.begin() else { return }
        errorMessage = nil
        session.notice = nil
        defer { draft.cancel() }
        do {
            let callback = try await webAuthenticationSession.authenticate(
                using: AuthFlow.authorizeURL(server: server, deviceName: name),
                callbackURLScheme: AuthFlow.callbackScheme,
                preferredBrowserSession: .shared
            )
            guard !Task.isCancelled else { return }
            switch AuthFlow.parseCallback(callback) {
            case .authorized(let token, _):
                session.completeLogin(server: server, token: token, deviceName: name)
            case .denied:
                errorMessage = .loginDenied
            case nil:
                errorMessage = .loginInvalidCallback
            }
        } catch let error as ASWebAuthenticationSessionError where error.code == .canceledLogin {
            return
        } catch {
            errorMessage = .loginFailed
        }
    }
}
