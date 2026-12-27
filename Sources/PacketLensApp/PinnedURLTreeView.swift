import PacketLensCore
import SwiftUI

struct PinnedURLTreeRowsView: View {
    let sections: [PinnedHostSection]
    let selectedEndpointKey: String?
    let selectedPathPrefix: String?
    let representativeFlow: (String, String?) -> CaptureFlow?
    let onSelectHost: (PinnedHostSection) -> Void
    let onSelectPath: (PinnedHostSection, PinnedPathNode) -> Void
    @Binding var collapsedHosts: Set<String>
    @Binding var collapsedPaths: Set<String>
    @Binding var expandedPinnedURLs: Set<String>
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(spacing: 1) {
            ForEach(sections) { section in
                if section.isHostPinned {
                    hostRow(section)
                    if !collapsedHosts.contains(section.id) {
                        ForEach(section.pathNodes) { node in
                            PinnedPathNodeRow(
                                node: node,
                                endpointKey: section.endpointKey,
                                representativeFlow: representativeFlow,
                                depth: 0,
                                selectedEndpointKey: selectedEndpointKey,
                                selectedPathPrefix: selectedPathPrefix,
                                collapsedPaths: $collapsedPaths,
                                onSelect: { selectedNode in onSelectPath(section, selectedNode) }
                            )
                        }
                    }
                }
                ForEach(section.urlEntries) { entry in
                    PinnedURLEntryRow(
                        entry: entry,
                        representativeFlow: representativeFlow,
                        expandedPinnedURLs: $expandedPinnedURLs,
                        selectedEndpointKey: selectedEndpointKey,
                        selectedPathPrefix: selectedPathPrefix,
                        collapsedPaths: $collapsedPaths,
                        onSelect: { node in onSelectPath(section, node) }
                    )
                }
            }
        }
    }

    private func hostRow(_ section: PinnedHostSection) -> some View {
        let isCollapsed = collapsedHosts.contains(section.id)
        let isSelected = selectedEndpointKey == section.endpointKey && selectedPathPrefix == nil
        return HStack(spacing: 5) {
            Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                .font(.system(size: 8.5, weight: .bold))
                .foregroundStyle(.secondary)
                .frame(width: 14, height: 20)

            Image(systemName: section.isHostPinned ? "mappin.and.ellipse" : "link")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(isSelected ? Theme.iconSelected : Theme.icon)
                .frame(width: 15)

            Text(section.endpointKey)
                .font(.system(size: 11.8, weight: isSelected ? .semibold : .medium, design: .monospaced))
                .foregroundStyle(isSelected ? Theme.textPrimary : Theme.textSecondary)
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer(minLength: 3)
            if section.totalCount > 0 {
                Text("\(section.totalCount)")
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(isSelected ? Theme.textSecondary : Theme.textTertiary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(Theme.subtleFill, in: Capsule())
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4.5)
        .background(isSelected ? Theme.selection : Color.clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture {
            if !section.pathNodes.isEmpty {
                if isCollapsed {
                    collapsedHosts.remove(section.id)
                } else {
                    collapsedHosts.insert(section.id)
                }
            }
            onSelectHost(section)
        }
        .contextMenu {
            hostContextMenu(section)
        }
    }

    @ViewBuilder
    private func hostContextMenu(_ section: PinnedHostSection) -> some View {
        let flow = representativeFlow(section.endpointKey, nil)
        Button(section.isHostPinned ? "取消固定域名/IP" : "固定域名/IP") {
            model.togglePinnedHostKey(section.endpointKey)
        }
        Divider()
        Button("新建本地映射…") {
            model.beginLocalMapping(matchPattern: section.endpointKey, suggestedName: section.endpointKey)
        }
        Button("新建远程映射…") {
            model.beginRemoteMapping(matchPattern: section.endpointKey, suggestedName: section.endpointKey)
        }
        Button("设置断点…") {
            model.beginBreakpoint(matchPattern: section.endpointKey, suggestedName: section.endpointKey)
        }
        Divider()
        if let flow {
            Button(model.isSSLProxyingDisabled(for: flow.host) ? "启用 SSL 代理" : "禁用 SSL 代理") {
                model.toggleSSLProxying(for: flow.host)
            }
        }
        Divider()
        Button("导出此域名请求为 HAR…") {
            model.exportFlows(endpointKey: section.endpointKey)
        }
        Button("删除此域名下的全部请求", role: .destructive) {
            model.deleteFlows(endpointKey: section.endpointKey)
        }
        Divider()
        Button("复制域名/IP") {
            model.copyToPasteboard(section.endpointKey)
        }
    }
}

private struct PinnedURLEntryRow: View {
    let entry: PinnedURLEntry
    let representativeFlow: (String, String?) -> CaptureFlow?
    @Binding var expandedPinnedURLs: Set<String>
    let selectedEndpointKey: String?
    let selectedPathPrefix: String?
    @Binding var collapsedPaths: Set<String>
    let onSelect: (PinnedPathNode) -> Void
    @EnvironmentObject private var model: AppModel

    private var isExpanded: Bool {
        expandedPinnedURLs.contains(entry.id)
    }

    private var isSelected: Bool {
        selectedEndpointKey == entry.endpointKey && selectedPathPrefix == entry.fullPath
    }

    private var syntheticNode: PinnedPathNode {
        PinnedPathNode(
            id: entry.fullPath,
            label: entry.fullPath,
            fullPath: entry.fullPath,
            directCount: 0,
            subtreeCount: entry.totalCount,
            isPinnedURL: true,
            children: entry.children
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                if !entry.children.isEmpty {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 7.8, weight: .bold))
                        .foregroundStyle(.tertiary)
                        .frame(width: 13, height: 18)
                } else {
                    Color.clear.frame(width: 13, height: 18)
                }

                Image(systemName: "link")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(isSelected ? Theme.iconSelected : Theme.icon)
                    .frame(width: 13)

                Text(entry.displayTitle)
                    .font(.system(size: 10.8, weight: isSelected ? .semibold : .regular, design: .monospaced))
                    .foregroundStyle(isSelected ? Theme.textPrimary : Theme.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(entry.displayTitle)

                Spacer(minLength: 2)
                if entry.totalCount > 0 {
                    Text("\(entry.totalCount)")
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
                if !entry.children.isEmpty {
                    if isExpanded {
                        expandedPinnedURLs.remove(entry.id)
                    } else {
                        expandedPinnedURLs.insert(entry.id)
                    }
                }
                onSelect(syntheticNode)
            }
            .contextMenu {
                contextMenu
            }

            if isExpanded {
                ForEach(entry.children) { child in
                    PinnedPathNodeRow(
                        node: child,
                        endpointKey: entry.endpointKey,
                        representativeFlow: representativeFlow,
                        depth: 1,
                        selectedEndpointKey: selectedEndpointKey,
                        selectedPathPrefix: selectedPathPrefix,
                        collapsedPaths: $collapsedPaths,
                        onSelect: onSelect
                    )
                }
            }
        }
    }

    @ViewBuilder
    private var contextMenu: some View {
        let flow = representativeFlow(entry.endpointKey, entry.fullPath)
        let pinnedKey = "\(entry.endpointKey)|\(entry.fullPath)"
        let pattern = "\(entry.endpointKey)\(entry.fullPath)"
        Button("取消固定 URL") {
            if let flow, model.isURLPinned(flow) {
                model.togglePinnedURL(for: flow)
            } else if let matchingKey = model.pinnedURLs.first(where: { $0.hasSuffix("://\(entry.endpointKey)\(entry.fullPath)") }) {
                model.togglePinnedURLKey(matchingKey)
            } else {
                model.pinnedURLs.removeAll { $0.hasSuffix(pattern) }
            }
        }
        Button("仅查看此路径") {
            onSelect(syntheticNode)
        }
        Divider()
        Button("新建本地映射…") {
            model.beginLocalMapping(matchPattern: pattern, suggestedName: pattern)
        }
        Button("新建远程映射…") {
            model.beginRemoteMapping(matchPattern: pattern, suggestedName: pattern)
        }
        Button("设置断点…") {
            model.beginBreakpoint(matchPattern: pattern, suggestedName: pattern, method: flow?.method ?? "ANY")
        }
        Divider()
        Button("复制 URL") {
            if let flow {
                model.copyToPasteboard(flow.pinnedURLKey)
            } else {
                model.copyToPasteboard("https://\(entry.endpointKey)\(entry.fullPath)")
            }
        }
        Divider()
        Button("导出该路径下请求为 HAR…") {
            model.exportFlows(endpointKey: entry.endpointKey, pathPrefix: entry.fullPath)
        }
        Button("删除该路径下的全部请求", role: .destructive) {
            model.deleteFlows(endpointKey: entry.endpointKey, pathPrefix: entry.fullPath)
        }
        Divider()
        Button("复制路径") {
            model.copyToPasteboard(entry.fullPath)
        }
    }
}

private struct PinnedPathNodeRow: View {
    let node: PinnedPathNode
    let endpointKey: String
    let representativeFlow: (String, String?) -> CaptureFlow?
    let depth: Int
    let selectedEndpointKey: String?
    let selectedPathPrefix: String?
    @Binding var collapsedPaths: Set<String>
    let onSelect: (PinnedPathNode) -> Void
    @EnvironmentObject private var model: AppModel

    private var collapseKey: String {
        "\(endpointKey)|\(node.id)"
    }

    private var isCollapsed: Bool {
        collapsedPaths.contains(collapseKey)
    }

    private var isSelected: Bool {
        selectedEndpointKey == endpointKey && selectedPathPrefix == node.fullPath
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
                if node.isPinnedURL {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 7.5))
                        .foregroundStyle(Theme.icon)
                }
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
            .contextMenu {
                pathContextMenu
            }

            if !isCollapsed {
                ForEach(node.children) { child in
                    PinnedPathNodeRow(
                        node: child,
                        endpointKey: endpointKey,
                        representativeFlow: representativeFlow,
                        depth: depth + 1,
                        selectedEndpointKey: selectedEndpointKey,
                        selectedPathPrefix: selectedPathPrefix,
                        collapsedPaths: $collapsedPaths,
                        onSelect: onSelect
                    )
                }
            }
        }
    }

    private var matchingPinnedURLKey: String? {
        let suffix = "://\(endpointKey)\(node.fullPath)"
        return model.pinnedURLs.first { $0.hasSuffix(suffix) }
    }

    @ViewBuilder
    private var pathContextMenu: some View {
        let flow = representativeFlow(endpointKey, node.fullPath)
        let matchingKey = matchingPinnedURLKey
        let isPinned = flow.map { model.isURLPinned($0) } ?? (matchingKey != nil)

        if let flow {
            Button(isPinned ? "取消固定 URL" : "固定 URL") {
                model.togglePinnedURL(for: flow)
            }
        } else if let matchingKey {
            Button("取消固定 URL") {
                model.togglePinnedURLKey(matchingKey)
            }
        }
        Button("仅查看此路径") {
            onSelect(node)
        }
        Divider()
        let pattern = "\(endpointKey)\(node.fullPath)"
        Button("新建本地映射…") {
            model.beginLocalMapping(matchPattern: pattern, suggestedName: pattern)
        }
        Button("新建远程映射…") {
            model.beginRemoteMapping(matchPattern: pattern, suggestedName: pattern)
        }
        Button("设置断点…") {
            model.beginBreakpoint(
                matchPattern: pattern,
                suggestedName: pattern,
                method: flow?.method ?? "ANY"
            )
        }
        Divider()
        if let flow {
            Button("复制 URL") {
                model.copyToPasteboard(flow.pinnedURLKey)
            }
        } else if let matchingKey {
            Button("复制 URL") {
                model.copyToPasteboard(matchingKey)
            }
        }
        Divider()
        Button("导出该路径下请求为 HAR…") {
            model.exportFlows(endpointKey: endpointKey, pathPrefix: node.fullPath)
        }
        Button("删除该路径下的全部请求", role: .destructive) {
            model.deleteFlows(endpointKey: endpointKey, pathPrefix: node.fullPath)
        }
        Divider()
        Button("复制路径") {
            model.copyToPasteboard(node.fullPath)
        }
    }
}
