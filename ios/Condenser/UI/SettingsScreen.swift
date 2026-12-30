import SwiftUI
import CondenserKit

/// 由设置 tab 提供 NavigationStack。退出只撤掉本机登录，不吊销网页版授权。
struct SettingsScreen: View {
    @Environment(AuthSession.self) private var auth
    @Environment(ReaderSession.self) private var reader
    @Environment(\.dynamicTypeSize) private var size
    @AppStorage(FontScale.storageKey) private var fontScaleRaw = FontScale.default.rawValue
    @AppStorage(Purifier.storageKey) private var purifierEnabled = false
    @State private var confirmSignOut = false
    @State private var confirmClear = false
    @State private var signingOut = false
    @State private var draft = ForwardChannelDraft()
    @AccessibilityFocusState private var statusFocused: Bool

    private var fontScale: FontScale { FontScale(storedValue: fontScaleRaw) }

    var body: some View {
        Form {
            Section {
                fontScaleSlider
                FontScalePreviewCard(scale: fontScale)
                LabeledContent { Text(.settingsAppearanceSystem) } label: { Text(.settingsAppearance) }
                if InterfaceLanguageRow.isAvailable { InterfaceLanguageRow() }
                Toggle(.settingsReaderProxy, isOn: $purifierEnabled)
                    .frame(minHeight: 44)
                    .onChange(of: purifierEnabled) { _, on in
                        if on { Purifier.shared.prefetchIfNeeded() }
                    }
            } header: {
                Text(.settingsReading)
            } footer: {
                Text(.settingsReadingHelp)
                    .foregroundStyle(Color(uiColor: .label))
            }
            forwardSection
            Section(.settingsServerAndDevice) {
                LabeledContent { Text(auth.serverURL?.absoluteString ?? "—") } label: { Text(.settingsServerAddress) }
                LabeledContent { Text(auth.deviceName ?? Platform.deviceName) } label: { Text(.commonDeviceName) }
            }
            Section {
                LabeledContent { Text(appVersion) } label: { Text(.settingsVersion) }
                Button(.settingsSignOut, role: .destructive) { confirmSignOut = true }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .disabled(signingOut || draft.saving)
                    .alert(.settingsSignOutConfirm, isPresented: $confirmSignOut) {
                        Button(.settingsSignOut, role: .destructive) {
                            signingOut = true
                            Task {
                                await reader.readReporter.flushNow()
                                if auth.reader === reader { auth.signOut() }
                            }
                        }
                        Button(.commonCancel, role: .cancel) {}
                    } message: {
                        Text(.settingsSignOutWarning)
                    }
            } footer: {
                Text(.settingsRevokeHelp)
                    .foregroundStyle(Color(uiColor: .label))
            }
        }
        .readerNavigationTitle(.navSettings)
        .macSidebarToggleToolbar()
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if let meta = try? await reader.api.appMeta(), !Task.isCancelled {
                draft.load(meta.forwardChannel)
            }
        }
    }

    private var forwardSection: some View {
        Section {
            TextField(text: Binding(get: { draft.text }, set: { draft.edit($0) })) { Text(.settingsForwardChannelPlaceholder) }
                .accessibilityLabel(.settingsForwardChannel)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .frame(minHeight: 44)
                .onSubmit { requestSave() }
            Button {
                requestSave()
            } label: {
                Text(draft.saving ? .settingsForwardChannelSaving
                    : draft.requiresClearConfirmation ? .settingsForwardChannelClear : .commonSave)
                    .frame(minHeight: 44)
            }
            .alert(.settingsForwardChannelClearConfirm, isPresented: $confirmClear) {
                Button(.settingsForwardChannelClear, role: .destructive) { save(confirmClear: true) }
                Button(.commonCancel, role: .cancel) {}
            } message: {
                Text(.settingsForwardChannelClearWarning)
            }
        } header: {
            Text(.settingsForwardChannel)
        } footer: {
            if let error = draft.error {
                Label(error, systemImage: "exclamationmark.circle")
                    .accessibilityFocused($statusFocused)
            } else if draft.saved {
                Label(draft.text.isEmpty ? .settingsForwardChannelCleared : .settingsForwardChannelSaved, systemImage: "checkmark")
                    .accessibilityFocused($statusFocused)
            } else {
                Text(.settingsForwardChannelHelp)
                    .foregroundStyle(Color(uiColor: .label))
            }
        }
        .disabled(draft.saving || signingOut)
        .sensoryFeedback(.success, trigger: draft.saved) { _, saved in saved }
        .onChange(of: draft.saving) { _, saving in statusFocused = !saving }
    }

    private func requestSave() {
        if draft.requiresClearConfirmation { confirmClear = true } else { save() }
    }

    private func save(confirmClear: Bool = false) {
        guard let value = draft.beginSave(confirmClear: confirmClear) else { return }
        Task {
            do {
                let meta = try await reader.api.setForwardChannel(value)
                draft.complete(meta.forwardChannel)
            } catch {
                draft.failed()
            }
        }
    }

    private var appVersion: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        return "\(short) (\(build))"
    }

    /// 离散滑块（4 档）+ 档位标签；标签可直接点选
    private var fontScaleSlider: some View {
        VStack(spacing: 4) {
            LabeledContent { Text(fontScale.displayName) } label: { Text(.settingsFontSize) }
            Slider(
                value: Binding(
                    get: { Double(fontScale.sliderIndex) },
                    set: { fontScaleRaw = FontScale(sliderIndex: Int($0.rounded())).rawValue }),
                in: 0...Double(FontScale.allCases.count - 1),
                step: 1)
            .frame(minHeight: 44)
            .accessibilityLabel(.settingsFontSize)
            .accessibilityValue(fontScale.displayName)
            let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout())
            layout {
                ForEach(FontScale.allCases, id: \.self) { scale in
                    Button {
                        fontScaleRaw = scale.rawValue
                    } label: {
                        Text(scale.displayName)
                            .font(.subheadline.weight(scale == fontScale ? .bold : .regular))
                            .foregroundStyle(scale == fontScale ? Color.accentColor : .primary)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(scale == fontScale ? .isSelected : [])
                }
            }
        }
    }
}

/// 界面语言由系统的单 app 语言设置决定，这里只负责带路，app 内不做切换。
private struct InterfaceLanguageRow: View {
    /// 英文资源写好之前不显示这一行：只有一种语言时系统设置里没有可选项
    static let isAvailable = false

    @Environment(\.openURL) private var openURL

    var body: some View {
        if Platform.isMac {
            LabeledContent { Text(.settingsDisplayLanguagePath) } label: { Text(.settingsDisplayLanguage) }
        } else {
            Button(.settingsDisplayLanguage) {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
            .frame(minHeight: 44)
        }
    }
}

/// 与时间线共用字号档位和文字样式，静态预览无需频道数据。
private struct FontScalePreviewCard: View {
    let scale: FontScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Circle()
                    .fill(Color.feedAction.opacity(0.12))
                    .frame(width: 36, height: 36)
                    .overlay {
                        Text(.settingsPreviewAvatar)
                            .font(.system(size: 36 * 0.45, weight: .semibold))
                            .foregroundStyle(Color.feedAction)
                    }
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(.settingsPreviewChannel)
                        .readingFont(.feedBody, weight: contrast == .increased ? .bold : .semibold)
                    Text(.settingsPreviewTime)
                        .readingFont(.footnote)
                        .foregroundStyle(Color.feedMetadata)
                }
                Spacer(minLength: 0)
                FeedToggleIcon(symbol: "star", selected: false, color: .feedMetadata)
                    .frame(width: 44, height: 44)
                    .accessibilityHidden(true)
            }
            Text(.settingsPreviewBody)
                .readingFont(.feedBody)
        }
        .padding(.vertical, 4)
        .readingFontScale(scale)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: scale)
    }
}
