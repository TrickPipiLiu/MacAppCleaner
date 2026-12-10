import Foundation
import AppKit
import SwiftUI
import Quartz

/// 原生 macOS QuickLook 快速预览控制器（支持任意文件/包的零拷贝预览，不修改磁盘内容）
@MainActor
final class QuickLookPreviewController: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {

    static let shared = QuickLookPreviewController()

    private var previewURLs: [URL] = []

    private override init() {
        super.init()
    }

    func preview(path: String) {
        let url = URL(fileURLWithPath: path).standardizedFileURL
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        previewURLs = [url]

        guard let panel = QLPreviewPanel.shared() else { return }
        panel.dataSource = self
        panel.delegate = self
        panel.reloadData()
        panel.makeKeyAndOrderFront(nil)
    }

    /// 原生 Finder 风格 Space 切换预览：若当前正在预览同一路径则关闭面板，否则打开/切换到新路径
    func togglePreview(path: String) {
        let url = URL(fileURLWithPath: path).standardizedFileURL
        guard FileManager.default.fileExists(atPath: url.path) else { return }

        if QLPreviewPanel.sharedPreviewPanelExists(),
           let panel = QLPreviewPanel.shared(),
           panel.isVisible,
           previewURLs.first == url {
            panel.orderOut(nil)
            return
        }
        preview(path: url.path)
    }

    static func copyPathToPasteboard(_ path: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(path, forType: .string)
    }

    // MARK: - QLPreviewPanelDataSource

    nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        MainActor.assumeIsolated { previewURLs.count }
    }

    nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        MainActor.assumeIsolated {
            guard index >= 0 && index < previewURLs.count else { return nil }
            return previewURLs[index] as NSURL
        }
    }
}

/// 统一设计的轻量 QuickLook 快速预览图标按钮（与 FinderRevealButton 尺寸、悬停手感一致）
struct QuickLookPreviewButton: View {
    let path: String
    var tooltip: String = "快速预览文件内容 (QuickLook)"
    @StateObject private var hoverState = HoverStateBox()

    var body: some View {
        Button {
            QuickLookPreviewController.shared.preview(path: path)
        } label: {
            Image(systemName: "eye")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(hoverState.isHovered ? AppTheme.brand : AppTheme.textSecondary)
                .frame(width: 28, height: 28)
                .background {
                    ZStack {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(AppTheme.subtleFill)
                            .opacity(hoverState.isHovered ? 0.0 : 1.0)
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(AppTheme.brand.opacity(0.11))
                            .opacity(hoverState.isHovered ? 1.0 : 0.0)
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.14)) {
                hoverState.isHovered = inside
            }
        }
        .help(tooltip)
        .accessibilityLabel(tooltip)
    }
}
