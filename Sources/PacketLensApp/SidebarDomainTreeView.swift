import PacketLensCore
import SwiftUI

struct SidebarDomainTreeRowsView: View {
    let sections: [SidebarHostSection]
    let selectedDomain: String?
    let selectedPathPrefix: String?
    let representativeFlow: (String, String?) -> CaptureFlow?
    @Binding var expandedHosts: Set<String>
    @Binding var collapsedPaths: Set<String>
    let onSelectHost: (SidebarHostSection) -> Void
    let onSelectPath: (SidebarHostSection, PinnedPathNode) -> Void

    var body: some View {
        VStack(spacing: 1) {
            ForEach(sections) { section in
                DomainHostRow(
                    section: section,
                    isExpanded: expandedHosts.contains(section.id),
                    isSelected: selectedDomain == section.host && selectedPathPrefix == nil,
                    representativeFlow: representativeFlow,
                    onToggle: { toggleExpansion(section) },
                    onSelect: { onSelectHost(section) }
                )

                if expandedHosts.contains(section.id) {
                    ForEach(section.pathNodes) { node in
                        DomainPathNodeRow(
                            node: node,
                            host: section.host,
                            displayHost: section.displayHost,
                            depth: 0,
                            selectedDomain: selectedDomain,
                            selectedPathPrefix: selectedPathPrefix,
                            representativeFlow: representativeFlow,
                            collapsedPaths: $collapsedPaths,
                            onSelect: { onSelectPath(section, $0) }
                        )
                    }
                }
            }
        }
    }

    private func toggleExpansion(_ section: SidebarHostSection) {
        if expandedHosts.contains(section.id) {
            expandedHosts.remove(section.id)
        } else {
            expandedHosts.insert(section.id)
        }
    }
}

private struct DomainHostRow: View {
    let section: SidebarHostSection
    let isExpanded: Bool
    let isSelected: Bool
    let representativeFlow: (String, String?) -> CaptureFlow?
    let onToggle: () -> Void
    let onSelect: () -> Void
    @EnvironmentObject private var model: AppModel

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                .font(.system(size: 8.5, weight: .bold))
                .foregroundStyle(.secondary)
                .frame(width: 14, height: 20)

            Image(systemName: "globe")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(isSelected ? Theme.iconSelected : Theme.icon)
                .frame(width: 16)

            Text(section.displayHost)
                .font(.system(size: 11.8, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? Theme.textPrimary : Theme.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .help(section.displayHost)

            Spacer(minLength: 3)
            Text("\(section.totalCount)")
                .font(.system(size: 9.8, weight: .regular, design: .monospaced))
                .foregroundStyle(isSelected ? Theme.textSecondary : Theme.textTertiary)
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(Theme.subtleFill, in: Capsule())
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4.5)
        .background(isSelected ? Theme.selection : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture {
            if !section.pathNodes.isEmpty {
                onToggle()
            }
            onSelect()
        }
        .contextMenu { contextMenu }
    }

    @ViewBuilder
    private var contextMenu: some View {
        let flow = representativeFlow(section.host, nil)
        if let flow {
            Button(model.isHostPinned(flow) ? "取消固定域名/IP" : "固定域名/IP") {
                model.togglePinnedHost(for: flow)
            }
        } else {
            Button(model.pinnedHosts.contains(section.host) ? "取消固定域名/IP" : "固定域名/IP") {
                model.togglePinnedHostKey(section.host)
            }
        }
        Button("仅查看此域名") {
            onSelect()
        }
        Divider()
        Button("新建本地映射…") {
            model.beginLocalMapping(matchPattern: section.host, suggestedName: section.displayHost)
        }
        Button("新建远程映射…") {
            model.beginRemoteMapping(matchPattern: section.host, suggestedName: section.displayHost)
        }
        Button("设置断点…") {
            model.beginBreakpoint(matchPattern: section.host, suggestedName: section.displayHost)
        }
        if let flow {
            Divider()
            Button(model.isSSLProxyingDisabled(for: flow.host) ? "启用 SSL 代理" : "禁用 SSL 代理") {
                model.toggleSSLProxying(for: flow.host)
            }
        }
        Divider()
        Button("导出此域名请求为 HAR…") {
            model.exportFlows(host: section.host)
        }
        Button("删除此域名下的全部请求", role: .destructive) {
            model.deleteFlows(host: section.host)
        }
        Divider()
        Button("复制域名/IP") {
            model.copyToPasteboard(section.displayHost)
        }
    }
}

private struct DomainPathNodeRow: View {
    let node: PinnedPathNode
    let host: String
    let displayHost: String
    let depth: Int
    let selectedDomain: String?
    let selectedPathPrefix: String?
    let representativeFlow: (String, String?) -> CaptureFlow?
    @Binding var collapsedPaths: Set<String>
    let onSelect: (PinnedPathNode) -> Void
    @EnvironmentObject private var model: AppModel

    private var collapseKey: String {
        "\(host)|\(node.id)"
    }

    private var isCollapsed: Bool {
        collapsedPaths.contains(collapseKey)
    }

    private var isSelected: Bool {
        selectedDomain == host && selectedPathPrefix == node.fullPath
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Spacer().frame(width: CGFloat(depth) * 14 + 4)
                if !node.children.isEmpty {
                    Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                        .font(.system(size: 7.8, weight: .bold))
                        .foregroundStyle(.tertiary)
                        .frame(width: 13, height: 18)
                } else {
                    Color.clear.frame(width: 13, height: 18)
                }

                Text(node.label)
                    .font(.system(size: 10.8, weight: isSelected ? .semibold : .regular, design: .monospaced))
                    .foregroundStyle(isSelected ? Theme.textPrimary : Theme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(node.fullPath)

                Spacer(minLength: 2)
                if node.subtreeCount > 0 {
                    Text("\(node.subtreeCount)")
                        .font(.system(size: 8.8, weight: .medium, design: .monospaced))
                        .foregroundStyle(isSelected ? Theme.textSecondary : Theme.textTertiary)
                }
            }
            .padding(.leading, 6)
            .padding(.trailing, 8)
            .padding(.vertical, 3.5)
            .background(isSelected ? Theme.selection : Color.clear, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .contentShape(Rectangle())
            .onTapGesture {
                if !node.children.isEmpty {
                    if isCollapsed {
                        collapsedPaths.remove(collapseKey)
                    } else {
                        collapsedPaths.insert(collapseKey)
                    }
                }
                onSelect(node)
            }
            .contextMenu { contextMenu }

            if !isCollapsed {
                ForEach(node.children) { child in
                    DomainPathNodeRow(
                        node: child,
                        host: host,
                        displayHost: displayHost,
                        depth: depth + 1,
                        selectedDomain: selectedDomain,
                        selectedPathPrefix: selectedPathPrefix,
                        representativeFlow: representativeFlow,
                        collapsedPaths: $collapsedPaths,
                        onSelect: onSelect
                    )
                }
            }
        }
    }

    @ViewBuilder
    private var contextMenu: some View {
        let flow = representativeFlow(host, node.fullPath)
        let endpoint = flow?.endpointKey ?? host
        let pattern = "\(endpoint)\(node.fullPath)"
        let suggestedName = "\(displayHost)\(node.fullPath)"

        if let flow {
            Button(model.isURLPinned(flow) ? "取消固定 URL" : "固定 URL") {
                model.togglePinnedURL(for: flow)
            }
        }
        Button("仅查看此路径") {
            onSelect(node)
        }
        Divider()
        Button("新建本地映射…") {
            model.beginLocalMapping(matchPattern: pattern, suggestedName: suggestedName)
        }
        Button("新建远程映射…") {
            model.beginRemoteMapping(matchPattern: pattern, suggestedName: suggestedName)
        }
        Button("设置断点…") {
            model.beginBreakpoint(
                matchPattern: pattern,
                suggestedName: suggestedName,
                method: flow?.method ?? "ANY"
            )
        }
        Divider()
        if let flow {
            Button("复制 URL") {
                model.copyToPasteboard(flow.pinnedURLKey)
            }
        }
        Divider()
        Button("导出该路径下请求为 HAR…") {
            model.exportFlows(endpointKey: endpoint, pathPrefix: node.fullPath)
        }
        Button("删除该路径下的全部请求", role: .destructive) {
            model.deleteFlows(endpointKey: endpoint, pathPrefix: node.fullPath)
        }
        Divider()
        Button("复制路径") {
            model.copyToPasteboard(node.fullPath)
        }
    }
}
