// Gus/Services/Email/ComposeBodyExtractor.swift
import Foundation
import AppKit

/// Extracts bodyText, bodyHTML, and inline images from the NSAttributedString
/// produced by ComposeBodyEditor.
struct ComposeBodyExtractor {
    struct ExtractionResult {
        let bodyText: String
        let bodyHTML: String
        let inlineImages: [ComposeInlineImage]
    }

    static func extract(
        from attributedString: NSAttributedString,
        sessionID: UUID,
        stagingService: ComposeStagingService
    ) -> ExtractionResult {
        var htmlParts: [String] = []
        var plainTextParts: [String] = []
        var inlineImages: [ComposeInlineImage] = []
        var imageCounter = 0

        attributedString.enumerateAttributes(
            in: NSRange(location: 0, length: attributedString.length),
            options: []
        ) { attrs, range, _ in
            if let attachment = attrs[.attachment] as? NSTextAttachment,
               let imageData = attachment.contents ?? attachment.fileWrapper?.regularFileContents {

                imageCounter += 1
                let cid = "\(sessionID.uuidString)-img-\(imageCounter)"
                let filename = "inline-\(imageCounter).png"

                if let nsImage = NSImage(data: imageData),
                   let tiffData = nsImage.tiffRepresentation,
                   let rep = NSBitmapImageRep(data: tiffData),
                   let pngData = rep.representation(using: .png, properties: [:]) {

                    let fileURL = (try? stagingService.stageFile(
                        data: pngData,
                        filename: filename,
                        sessionID: sessionID
                    )) ?? URL(fileURLWithPath: "/dev/null")

                    let inlineImage = ComposeInlineImage(
                        id: UUID(),
                        contentID: cid,
                        filename: filename,
                        contentType: "image/png",
                        fileURL: fileURL
                    )
                    inlineImages.append(inlineImage)
                    htmlParts.append("<img src=\"cid:\(cid)\" alt=\"\(filename)\">")
                    plainTextParts.append("[Image: \(filename)]")
                }
            } else {
                let text = attributedString.attributedSubstring(from: range).string
                let escaped = text
                    .replacingOccurrences(of: "&", with: "&amp;")
                    .replacingOccurrences(of: "<", with: "&lt;")
                    .replacingOccurrences(of: ">", with: "&gt;")
                let htmlText = escaped.replacingOccurrences(of: "\n", with: "<br>\n")
                htmlParts.append(htmlText)
                plainTextParts.append(text)
            }
        }

        let bodyHTML = "<html><body>\(htmlParts.joined())</body></html>"
        let bodyText = plainTextParts.joined()

        return ExtractionResult(
            bodyText: bodyText,
            bodyHTML: bodyHTML,
            inlineImages: inlineImages
        )
    }
}
