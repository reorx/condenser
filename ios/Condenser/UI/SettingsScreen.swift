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
                LabeledContent("主题", value: "跟随系统")
                Toggle("阅读代理", isOn: $purifierEnabled)
                    .frame(minHeight: 44)
                    .onChange(of: purifierEnabled) { _, on in
                        if on { Purifier.shared.prefetchIfNeeded() }
                    }
            } header: {
                Text("阅读")
            } footer: {
                Text("网页和 X 帖子可用阅读代理。X 主页、Telegram 链接和底栏的 X 图标直达原站。")
                    .foregroundStyle(Color(uiColor: .label))
            }
            forwardSection
            Section("服务器和设备") {
                LabeledContent("地址", value: auth.serverURL?.absoluteString ?? "—")
                LabeledContent("设备名", value: auth.deviceName ?? Platform.deviceName)
            }
            Section {
                LabeledContent("版本", value: appVersion)
                Button("退出登录", role: .destructive) { confirmSignOut = true }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .disabled(signingOut || draft.saving)
                    .alert("退出登录？", isPresented: $confirmSignOut) {
                        Button("退出登录", role: .destructive) {
                            signingOut = true
                            Task {
                                await reader.readReporter.flushNow()
                                if auth.reader === reader { auth.signOut() }
                            }
                        }
                        Button("取消", role: .cancel) {}
                    } message: {
                        Text("将清除本机的登录凭据、阅读位置和缓存，保留服务器地址和字号。服务器上的收藏和笔记不受影响。")
                    }
            } footer: {
                Text("如需撤销设备授权，请在网页版设置中操作。")
                    .foregroundStyle(Color(uiColor: .label))
            }
        }
        .readerNavigationTitle("设置")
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
            TextField("@channel 或 t.me 链接", text: Binding(get: { draft.text }, set: { draft.edit($0) }))
                .accessibilityLabel("转发目标")
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .frame(minHeight: 44)
                .onSubmit { requestSave() }
            Button {
                requestSave()
            } label: {
                Text(draft.saving ? "正在保存" : (draft.requiresClearConfirmation ? "清空转发目标" : "保存"))
                    .frame(minHeight: 44)
            }
            .alert("清空转发目标？", isPresented: $confirmClear) {
                Button("清空转发目标", role: .destructive) { save(confirmClear: true) }
                Button("取消", role: .cancel) {}
            } message: {
                Text("所有设备都将无法转发到频道，直到重新设置目标。已发送的消息不会删除。")
            }
        } header: {
            Text("转发目标")
        } footer: {
            if let error = draft.error {
                Label(error, systemImage: "exclamationmark.circle")
                    .accessibilityFocused($statusFocused)
            } else if draft.saved {
                Label(draft.text.isEmpty ? "已清空转发目标" : "已保存", systemImage: "checkmark")
                    .accessibilityFocused($statusFocused)
            } else {
                Text("设置转发到的频道。删除内容后可清空转发目标。")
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
            LabeledContent("阅读字号", value: fontScale.displayName)
            Slider(
                value: Binding(
                    get: { Double(fontScale.sliderIndex) },
                    set: { fontScaleRaw = FontScale(sliderIndex: Int($0.rounded())).rawValue }),
                in: 0...Double(FontScale.allCases.count - 1),
                step: 1)
            .frame(minHeight: 44)
            .accessibilityLabel("阅读字号")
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
                        Text("凝")
                            .font(.system(size: 36 * 0.45, weight: .semibold))
                            .foregroundStyle(Color.feedAction)
                    }
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Condenser 精选")
                        .readingFont(.feedBody, weight: contrast == .increased ? .bold : .semibold)
                    Text("5 分钟前")
                        .readingFont(.footnote)
                        .foregroundStyle(Color.feedMetadata)
                }
                Spacer(minLength: 0)
                FeedToggleIcon(symbol: "star", selected: false, color: .feedMetadata)
                    .frame(width: 44, height: 44)
                    .accessibilityHidden(true)
            }
            Text("这是消息卡片的字号预览。滑动上方滑块，正文会像这样实时缩放，方便找到最舒适的阅读大小。")
                .readingFont(.feedBody)
        }
        .padding(.vertical, 4)
        .readingFontScale(scale)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: scale)
    }
}
