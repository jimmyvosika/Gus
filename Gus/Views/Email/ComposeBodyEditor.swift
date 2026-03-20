// Gus/Views/Email/ComposeBodyEditor.swift
import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Rich text editor for email compose body.
/// Wraps NSTextView to support inline images via NSTextAttachment,
/// drag-and-drop, and clipboard paste.
struct ComposeBodyEditor: NSViewRepresentable {
    @Binding var attributedText: NSAttributedString
    var onNonImageDrop: ([URL]) -> Void

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true

        let textView = ComposeTextView()
        textView.minSize = NSSize(width: 0, height: 200)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainerInset = NSSize(width: 8, height: 8)
        textView.isRichText = true
        textView.allowsUndo = true
        textView.isEditable = true
        textView.isSelectable = true
        textView.font = NSFont.systemFont(ofSize: 14)
        textView.delegate = context.coordinator
        textView.nonImageDropHandler = context.coordinator

        // Register for drag types
        textView.registerForDraggedTypes([.fileURL, .png, .tiff])

        scrollView.documentView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView else { return }
        if textView.attributedString() != attributedText && !context.coordinator.isEditing {
            textView.textStorage?.setAttributedString(attributedText)
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    class Coordinator: NSObject, NSTextViewDelegate, NonImageDropHandler {
        let parent: ComposeBodyEditor
        var isEditing = false

        init(parent: ComposeBodyEditor) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            isEditing = true
            parent.attributedText = textView.attributedString()
            isEditing = false
        }

        func handleNonImageDrop(urls: [URL]) {
            let handler = parent.onNonImageDrop
            Task { @MainActor in
                handler(urls)
            }
        }
    }
}

protocol NonImageDropHandler: AnyObject {
    func handleNonImageDrop(urls: [URL])
}

class ComposeTextView: NSTextView {
    weak var nonImageDropHandler: NonImageDropHandler?

    private static let imageUTTypes: Set<String> = [
        UTType.png.identifier, UTType.jpeg.identifier,
        UTType.gif.identifier, UTType.tiff.identifier,
        UTType.bmp.identifier, UTType.heic.identifier,
        UTType.webP.identifier
    ]

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        return .copy
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        guard let items = sender.draggingPasteboard.pasteboardItems else { return false }

        var imageURLs: [URL] = []
        var nonImageURLs: [URL] = []

        for item in items {
            if let urlString = item.string(forType: .fileURL),
               let url = URL(string: urlString) {
                let uti = UTType(filenameExtension: url.pathExtension) ?? .data
                if uti.conforms(to: .image) {
                    imageURLs.append(url)
                } else {
                    nonImageURLs.append(url)
                }
            }
        }

        for url in imageURLs {
            insertImageAtCursor(url: url)
        }

        if !nonImageURLs.isEmpty {
            nonImageDropHandler?.handleNonImageDrop(urls: nonImageURLs)
        }

        return !imageURLs.isEmpty || !nonImageURLs.isEmpty
    }

    override func paste(_ sender: Any?) {
        let pb = NSPasteboard.general

        if let imageData = pb.data(forType: .png) ?? pb.data(forType: .tiff) {
            if let image = NSImage(data: imageData) {
                insertImageAtCursor(image: image, filename: generatePasteFilename())
                return
            }
        }

        if let urls = pb.readObjects(forClasses: [NSURL.self]) as? [URL] {
            let imageURLs = urls.filter { UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) == true }
            if !imageURLs.isEmpty {
                for url in imageURLs {
                    insertImageAtCursor(url: url)
                }
                return
            }
        }

        super.paste(sender)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event) ?? NSMenu()
        let insertImageItem = NSMenuItem(
            title: "Insert Image...",
            action: #selector(insertImageFromPicker),
            keyEquivalent: ""
        )
        insertImageItem.target = self
        menu.addItem(NSMenuItem.separator())
        menu.addItem(insertImageItem)
        return menu
    }

    @objc private func insertImageFromPicker() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false

        if panel.runModal() == .OK, let url = panel.url {
            insertImageAtCursor(url: url)
        }
    }

    private func insertImageAtCursor(url: URL) {
        guard let image = NSImage(contentsOf: url) else { return }
        insertImageAtCursor(image: image, filename: url.lastPathComponent)
    }

    private func insertImageAtCursor(image: NSImage, filename: String) {
        let maxWidth: CGFloat = 500
        let displayImage: NSImage
        if image.size.width > maxWidth {
            let scale = maxWidth / image.size.width
            let newSize = NSSize(width: maxWidth, height: image.size.height * scale)
            displayImage = NSImage(size: newSize)
            displayImage.lockFocus()
            image.draw(in: NSRect(origin: .zero, size: newSize))
            displayImage.unlockFocus()
        } else {
            displayImage = image
        }

        let attachment = NSTextAttachment()
        let cell = NSTextAttachmentCell(imageCell: displayImage)
        attachment.attachmentCell = cell

        if let tiffData = image.tiffRepresentation {
            attachment.contents = tiffData
            attachment.fileType = UTType.tiff.identifier
        }

        let attrString = NSAttributedString(attachment: attachment)
        let insertion = NSMutableAttributedString(attributedString: attrString)
        insertion.append(NSAttributedString(string: "\n"))

        textStorage?.insert(insertion, at: selectedRange().location)
    }

    private func generatePasteFilename() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return "paste-\(formatter.string(from: Date())).png"
    }
}
