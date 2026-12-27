import PacketLensCore
import SwiftUI

struct ReplayEditorView: View {
    @EnvironmentObject private var model: AppModel
    @PanelDismiss private var dismiss
    @StateObject private var state: ComposeRequestState
    @State private var activeTab: ComposeRequestTab = .header
    @State private var responseTab: ComposeResponseTab = .header
    @State private var responseState: ComposeResponseState?
    @State private var responseSubtitle: String?
    @State private var isSending = false
    @State private var sendError: String?
    private let originalDraft: ReplayDraft

    init(
        draft: ReplayDraft,
        initialResponse: ReplayResponseResult? = nil,
        initialTab: ComposeRequestTab = .header
    ) {
        _state = StateObject(wrappedValue: ComposeRequestState(draft: draft))
        originalDraft = draft
        _activeTab = State(initialValue: initialTab)
        if let initialResponse {
            let state = ComposeResponseState(
                statusCode: initialResponse.statusCode,
                reason: initialResponse.reason,
                headers: initialResponse.headers,
                body: initialResponse.body
            )
            _responseState = State(initialValue: state)
            _responseTab = State(initialValue: .body)
            _responseSubtitle = State(
                initialValue: "\(String(format: "%.0f", initialResponse.durationMs)) ms · \(DisplayFormatter.bytes(initialResponse.body.count))"
            )
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            HSplitView {
                ComposeRequestPanelView(
                    state: state,
                    tab: $activeTab,
                    isEditable: true,
                    showsTemplateMenu: true,
                    onTemplate: applyTemplate
                )
                .frame(minWidth: 420, idealWidth: 640, maxWidth: .infinity)

                responsePane
                    .frame(minWidth: 300, idealWidth: 460, maxWidth: .infinity)
            }
            Divider()
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .focusEffectDisabled()
        .background(Theme.panelBackground)
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            Picker("方法", selection: methodBinding) {
                ForEach(methodOptions, id: \.self) { method in
                    Text(method).tag(method)
                }
            }
            .labelsHidden()
            .frame(width: 94)

            TextField("请求 URL", text: urlBinding)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12, design: .monospaced))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Theme.sidebarBackground)
    }

    private var responsePane: some View {
        VStack(spacing: 0) {
            if let responseState {
                ComposeResponsePanelView(
                    state: responseState,
                    tab: $responseTab,
                    isEditable: false,
                    subtitle: responseSubtitle
                )
            } else {
                HStack(spacing: 13) {
                    Text("Response")
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(Theme.textPrimary)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Theme.panelHeaderBackground)
                Divider()

                VStack(spacing: 10) {
                    Spacer()
                    if let sendError {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.system(size: 20, weight: .light))
                            .foregroundStyle(Theme.red)
                        Text(sendError)
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.red)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 18)
                    } else if isSending {
                        ProgressView()
                            .controlSize(.small)
                        if let pending = model.pendingBreakpoint(for: state) {
                            Text(pending.phase == .request
                                 ? "请求已暂停在断点窗口，请在断点窗口点击 Continue 或 Execute"
                                 : "响应已暂停在断点窗口，请在断点窗口点击 Continue 或 Execute")
                                .font(.system(size: 11.5))
                                .foregroundStyle(Theme.orange)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 18)
                        } else {
                            Text("正在发送请求…")
                                .font(.system(size: 11.5))
                                .foregroundStyle(Theme.textSecondary)
                        }
                    } else {
                        Text("无响应数据")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Theme.textSecondary)
                    }
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.codeBackground)
            }
        }
        .background(Theme.panelBackground)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            ComposeTemplateMenuButton(onSelect: applyTemplate)

            if let rule = model.matchingBreakpointRule(for: state) {
                Label("命中断点规则「\(rule.name.isEmpty ? "无题" : rule.name)」，发送后会暂停在断点窗口", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.orange)
                    .lineLimit(1)
            } else {
                Text(model.isCapturing ? "通过 \(model.proxyAddress) 发送并记录" : "抓包未启动，请求会直接发送")
                    .font(.system(size: 10.5))
                    .foregroundStyle(model.isCapturing ? Theme.textTertiary : Theme.orange)
            }

            Spacer()

            Button {
                send()
            } label: {
                HStack(spacing: 6) {
                    if isSending {
                        ProgressView()
                            .controlSize(.mini)
                    } else {
                        Text("发送")
                    }
                    ShortcutKeyBadge(text: "⌘↩")
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.accent)
            .disabled(isSending || !state.canSendReplay)
            .keyboardShortcut(.return, modifiers: .command)
            .help("发送请求（⌘↩）")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Theme.sidebarBackground)
    }

    private var methodOptions: [String] {
        let base = ["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"]
        if base.contains(state.method) { return base }
        return [state.method] + base
    }

    private var methodBinding: Binding<String> {
        Binding(
            get: { state.method },
            set: { state.setMethod($0) }
        )
    }

    private var urlBinding: Binding<String> {
        Binding(
            get: { state.url },
            set: { state.setURL($0) }
        )
    }

    private func applyTemplate(_ template: ComposeTemplate) {
        if template == .restoreOriginal {
            state.replaceRequest(
                method: originalDraft.method,
                url: originalDraft.url,
                headers: ComposeRequestState.headers(from: originalDraft.headersText),
                body: Data(originalDraft.bodyText.utf8)
            )
        } else {
            state.applyTemplate(template)
        }
    }

    private func send() {
        guard !isSending else { return }
        isSending = true
        sendError = nil
        Task {
            let result = await model.sendComposeRequest(state)
            isSending = false
            switch result {
            case .success(let response):
                let state = ComposeResponseState(
                    statusCode: response.statusCode,
                    reason: response.reason,
                    headers: response.headers,
                    body: response.body
                )
                responseState = state
                var parts: [String] = []
                if let mapLocal = response.headers.firstValue(named: "X-PacketLens-Map-Local") {
                    parts.append("本地映射 · \(mapLocal)")
                } else if response.headers.containsHeader(named: "X-PacketLens-Mock") {
                    parts.append("Mock 响应")
                }
                parts.append("\(String(format: "%.0f", response.durationMs)) ms")
                parts.append(DisplayFormatter.bytes(response.body.count))
                responseSubtitle = parts.joined(separator: " · ")
                responseTab = .body
            case .failure(let error):
                sendError = error.localizedDescription
            }
        }
    }
}
