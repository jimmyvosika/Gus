// Gus/Views/Email/AttachmentQuickLookCoordinator.swift
import AppKit
import QuickLookUI

@MainActor
final class AttachmentQuickLookCoordinator: NSObject {
    static let shared = AttachmentQuickLookCoordinator()

    private var previewItems: [QLPreviewItem] = []

    func preview(fileURL: URL) {
        previewItems = [fileURL as NSURL]
        if let panel = QLPreviewPanel.shared() {
            panel.dataSource = self
            panel.delegate = self
            panel.makeKeyAndOrderFront(nil)
            panel.reloadData()
        }
    }
}

extension AttachmentQuickLookCoordinator: @preconcurrency QLPreviewPanelDataSource {
    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        previewItems.count
    }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        previewItems[index]
    }
}

extension AttachmentQuickLookCoordinator: @preconcurrency QLPreviewPanelDelegate {}
