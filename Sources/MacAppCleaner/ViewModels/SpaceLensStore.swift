import Foundation
import SwiftUI
import AppKit

/// 磁盘空间透视独立领域状态容器（隔离高频扫描进度与节点聚焦刷新，避免触发主窗口无关视图重绘）
@MainActor
final class SpaceLensStore: ObservableObject {

    @Published var preset: SpaceLensPreset = .userHome
    @Published var customURL: URL? = nil
    @Published var rootNode: SpaceLensNode? = nil
    @Published var breadcrumbIDs: [String] = []
    @Published var focusedNodeID: String? = nil
    @Published var isScanning: Bool = false
    @Published var isDrillingSubfolder: Bool = false
    @Published var progressFiles: Int = 0
    @Published var progressBytes: Int64 = 0
    @Published var skippedTCCProtected: Bool = false
    @Published var pendingTrashNode: SpaceLensNode? = nil
    @Published var showTrashConfirm: Bool = false

    private var activeCancelBox: SpaceLensCancelBox? = nil

    var onStatusBanner: ((StatusBanner) -> Void)?
    var onCleanupExecutingChanged: ((Bool) -> Void)?
    var onCleanupCompleted: ((CleanupExecutionResult, String) -> Void)?
    var onRefreshPermissionAndQueryFDA: (() -> Bool)?

    var breadcrumbNodes: [SpaceLensNode] {
        guard let root = rootNode else { return [] }
        var chain: [SpaceLensNode] = [root]
        var cursor = root
        for targetID in breadcrumbIDs.dropFirst() {
            if let next = cursor.children.first(where: { $0.id == targetID }) {
                chain.append(next)
                cursor = next
            } else {
                break
            }
        }
        return chain
    }

    var currentFolder: SpaceLensNode? {
        breadcrumbNodes.last
    }

    var focusedNode: SpaceLensNode? {
        guard let folder = currentFolder else { return nil }
        if let fID = focusedNodeID,
           let matched = folder.children.first(where: { $0.id == fID }) {
            return matched
        }
        return folder
    }

    func selectPreset(_ newPreset: SpaceLensPreset) {
        if newPreset == .custom {
            pickCustomFolder()
            return
        }
        preset = newPreset
        Task {
            await runScan()
        }
    }

    func pickCustomFolder() {
        let panel = NSOpenPanel()
        panel.title = "选择要进行空间占比透视的文件夹"
        panel.prompt = "开始透视分析"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.showsHiddenFiles = false

        if panel.runModal() == .OK, let url = panel.url {
            let std = url.standardizedFileURL
            if let rejectReason = SpaceLensScanner.validateScanRoot(std) {
                onStatusBanner?(
                    StatusBanner(
                        isWarning: true,
                        title: "不支持直接透视该系统目录",
                        detail: rejectReason
                    )
                )
                return
            }
            customURL = std
            preset = .custom
            Task {
                await runScan()
            }
        }
    }

    func cancelScan() {
        activeCancelBox?.cancel()
        activeCancelBox = nil
        isScanning = false
    }

    func runScan() async {
        guard let targetURL = preset.resolveURL(customURL: customURL) else {
            return
        }
        if let rejectReason = SpaceLensScanner.validateScanRoot(targetURL) {
            onStatusBanner?(
                StatusBanner(
                    isWarning: true,
                    title: "无法扫描目标路径",
                    detail: rejectReason
                )
            )
            return
        }

        let hasFDA = onRefreshPermissionAndQueryFDA?() ?? PermissionManager.hasFullDiskAccess()
        let shouldSkipTCC = !hasFDA

        activeCancelBox?.cancel()
        let cancelBox = SpaceLensCancelBox()
        activeCancelBox = cancelBox

        isScanning = true
        progressFiles = 0
        progressBytes = 0
        focusedNodeID = nil
        skippedTCCProtected = shouldSkipTCC && (preset == .userHome || preset == .userLibrary)

        let scannedRoot = await Task.detached(priority: .userInitiated) { [weak self] () -> SpaceLensNode? in
            SpaceLensScanner.scanDirectory(
                at: targetURL,
                maxTreeDepth: 5,
                skipTCCProtectedSubtrees: shouldSkipTCC,
                shouldCancel: { cancelBox.isCancelled },
                progressHandler: { files, bytes in
                    Task { @MainActor [weak self] in
                        guard let self, self.activeCancelBox === cancelBox else { return }
                        self.progressFiles = files
                        self.progressBytes = bytes
                    }
                }
            )
        }.value

        guard activeCancelBox === cancelBox, !cancelBox.isCancelled else {
            return
        }

        if let root = scannedRoot {
            rootNode = root
            breadcrumbIDs = [root.id]
            focusedNodeID = root.children.first?.id
        }
        isScanning = false
    }

    func drillInto(_ node: SpaceLensNode) {
        guard node.isNavigableDirectory else {
            focusedNodeID = node.id
            return
        }

        if node.isChildrenLoaded {
            if !breadcrumbIDs.contains(node.id) {
                breadcrumbIDs.append(node.id)
            }
            focusedNodeID = node.children.first?.id
            return
        }

        guard !isDrillingSubfolder else { return }
        isDrillingSubfolder = true
        let targetURL = node.url
        let targetID = node.id
        let hasFDA = onRefreshPermissionAndQueryFDA?() ?? PermissionManager.hasFullDiskAccess()
        let shouldSkipTCC = !hasFDA

        Task {
            let loadedSubtree = await Task.detached(priority: .userInitiated) {
                SpaceLensScanner.scanDirectory(at: targetURL, maxTreeDepth: 4, skipTCCProtectedSubtrees: shouldSkipTCC)
            }.value

            isDrillingSubfolder = false
            if let loaded = loadedSubtree, let currentRoot = rootNode {
                rootNode = SpaceLensScanner.graftingLoadedSubtree(loaded, into: currentRoot)
                if !breadcrumbIDs.contains(targetID) {
                    breadcrumbIDs.append(targetID)
                }
                focusedNodeID = loaded.children.first?.id
            }
        }
    }

    func navigateBreadcrumb(toIndex index: Int) {
        guard index >= 0, index < breadcrumbIDs.count else { return }
        breadcrumbIDs = Array(breadcrumbIDs.prefix(index + 1))
        focusedNodeID = currentFolder?.children.first?.id
    }

    func stepUpParent() {
        guard breadcrumbIDs.count > 1 else { return }
        let exitedID = breadcrumbIDs.removeLast()
        focusedNodeID = exitedID
    }

    func requestTrash(_ node: SpaceLensNode) {
        let eligibility = SpaceLensScanner.trashEligibility(for: node)
        guard eligibility.canTrash else {
            onStatusBanner?(
                StatusBanner(
                    isWarning: true,
                    title: "已启用防误删锁定保护",
                    detail: eligibility.explanation
                )
            )
            return
        }
        pendingTrashNode = node
        showTrashConfirm = true
    }

    func executeTrash() async {
        guard let target = pendingTrashNode else { return }
        pendingTrashNode = nil
        onCleanupExecutingChanged?(true)

        let outcome = await Task.detached(priority: .userInitiated) {
            SpaceLensScanner.moveSpaceLensNodeToTrash(target)
        }.value

        onCleanupExecutingChanged?(false)

        if outcome.succeededCount > 0, let root = rootNode {
            let updated = SpaceLensScanner.removingTrashedNode(targetID: target.id, from: root)
            rootNode = updated.updatedRoot
            if focusedNodeID == target.id {
                focusedNodeID = currentFolder?.children.first?.id
            }
        }

        onCleanupCompleted?(outcome, "已将「\(target.name)」安全移入废纸篓")
    }
}

private final class SpaceLensCancelBox: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }
}
