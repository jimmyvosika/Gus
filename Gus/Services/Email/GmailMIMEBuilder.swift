// Gus/Services/Email/GmailMIMEBuilder.swift
import Foundation

struct GmailMIMEBuilder {

    static func buildRawMessage(
        data: EmailComposeData,
        inReplyTo: String? = nil,
        references: String? = nil
    ) -> String {
        let hasAttachments = !data.attachments.isEmpty
        let hasInlineImages = !data.inlineImages.isEmpty
        let hasHTML = !data.bodyHTML.isEmpty

        var message: String

        if hasAttachments || hasInlineImages {
            message = buildMultipartMessage(data: data, hasAttachments: hasAttachments, hasInlineImages: hasInlineImages, hasHTML: hasHTML, inReplyTo: inReplyTo, references: references)
        } else if hasHTML {
            message = buildAlternativeMessage(data: data, inReplyTo: inReplyTo, references: references)
        } else {
            message = buildPlainMessage(data: data, inReplyTo: inReplyTo, references: references)
        }

        return base64urlEncode(Data(message.utf8))
    }

    static func base64urlDecode(_ input: String) -> Data? {
        var base64 = input.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        let remainder = base64.count % 4
        if remainder > 0 { base64 += String(repeating: "=", count: 4 - remainder) }
        return Data(base64Encoded: base64)
    }

    // MARK: - Private

    private static func commonHeaders(data: EmailComposeData, inReplyTo: String?, references: String?) -> String {
        var lines = [String]()
        lines.append("To: \(data.toAddresses.joined(separator: ", "))")
        if !data.ccAddresses.isEmpty { lines.append("Cc: \(data.ccAddresses.joined(separator: ", "))") }
        if !data.bccAddresses.isEmpty { lines.append("Bcc: \(data.bccAddresses.joined(separator: ", "))") }
        lines.append("Subject: \(data.subject)")
        lines.append("MIME-Version: 1.0")
        if let inReplyTo { lines.append("In-Reply-To: \(inReplyTo)") }
        if let references { lines.append("References: \(references)") }
        return lines.joined(separator: "\r\n")
    }

    private static func buildPlainMessage(data: EmailComposeData, inReplyTo: String?, references: String?) -> String {
        var msg = commonHeaders(data: data, inReplyTo: inReplyTo, references: references)
        msg += "\r\nContent-Type: text/plain; charset=utf-8\r\n\r\n"
        msg += data.bodyText
        return msg
    }

    private static func buildAlternativeMessage(data: EmailComposeData, inReplyTo: String?, references: String?) -> String {
        let boundary = generateBoundary("alt")
        var msg = commonHeaders(data: data, inReplyTo: inReplyTo, references: references)
        msg += "\r\nContent-Type: multipart/alternative; boundary=\"\(boundary)\"\r\n\r\n"
        msg += "--\(boundary)\r\nContent-Type: text/plain; charset=utf-8\r\n\r\n\(data.bodyText)"
        msg += "\r\n--\(boundary)\r\nContent-Type: text/html; charset=utf-8\r\n\r\n\(data.bodyHTML)"
        msg += "\r\n--\(boundary)--"
        return msg
    }

    private static func buildMultipartMessage(data: EmailComposeData, hasAttachments: Bool, hasInlineImages: Bool, hasHTML: Bool, inReplyTo: String?, references: String?) -> String {
        let mixedBoundary = generateBoundary("mixed")
        let relatedBoundary = generateBoundary("related")
        let altBoundary = generateBoundary("alt")

        var msg = commonHeaders(data: data, inReplyTo: inReplyTo, references: references)
        msg += "\r\nContent-Type: multipart/mixed; boundary=\"\(mixedBoundary)\"\r\n\r\n"

        msg += "--\(mixedBoundary)\r\n"

        if hasInlineImages {
            msg += "Content-Type: multipart/related; boundary=\"\(relatedBoundary)\"\r\n\r\n"
            msg += "--\(relatedBoundary)\r\n"
            if hasHTML {
                msg += "Content-Type: multipart/alternative; boundary=\"\(altBoundary)\"\r\n\r\n"
                msg += "--\(altBoundary)\r\nContent-Type: text/plain; charset=utf-8\r\n\r\n\(data.bodyText)"
                msg += "\r\n--\(altBoundary)\r\nContent-Type: text/html; charset=utf-8\r\n\r\n\(data.bodyHTML)"
                msg += "\r\n--\(altBoundary)--\r\n"
            } else {
                msg += "Content-Type: text/plain; charset=utf-8\r\n\r\n\(data.bodyText)"
            }
            for image in data.inlineImages {
                if let imageData = try? Data(contentsOf: image.fileURL) {
                    msg += "\r\n--\(relatedBoundary)\r\n"
                    msg += "Content-Type: \(image.contentType); name=\"\(image.filename)\"\r\n"
                    msg += "Content-Disposition: inline; filename=\"\(image.filename)\"\r\n"
                    msg += "Content-Transfer-Encoding: base64\r\n"
                    msg += "Content-ID: <\(image.contentID)>\r\n\r\n"
                    msg += imageData.base64EncodedString(options: .lineLength76Characters)
                }
            }
            msg += "\r\n--\(relatedBoundary)--\r\n"
        } else if hasHTML {
            msg += "Content-Type: multipart/alternative; boundary=\"\(altBoundary)\"\r\n\r\n"
            msg += "--\(altBoundary)\r\nContent-Type: text/plain; charset=utf-8\r\n\r\n\(data.bodyText)"
            msg += "\r\n--\(altBoundary)\r\nContent-Type: text/html; charset=utf-8\r\n\r\n\(data.bodyHTML)"
            msg += "\r\n--\(altBoundary)--\r\n"
        } else {
            msg += "Content-Type: text/plain; charset=utf-8\r\n\r\n\(data.bodyText)"
        }

        for attachment in data.attachments {
            if let fileData = try? Data(contentsOf: attachment.fileURL) {
                msg += "\r\n--\(mixedBoundary)\r\n"
                msg += "Content-Type: \(attachment.contentType); name=\"\(attachment.filename)\"\r\n"
                msg += "Content-Disposition: attachment; filename=\"\(attachment.filename)\"\r\n"
                msg += "Content-Transfer-Encoding: base64\r\n\r\n"
                msg += fileData.base64EncodedString(options: .lineLength76Characters)
            }
        }

        msg += "\r\n--\(mixedBoundary)--"
        return msg
    }

    private static func generateBoundary(_ prefix: String) -> String {
        "\(prefix)-\(UUID().uuidString.prefix(12))"
    }

    private static func base64urlEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
