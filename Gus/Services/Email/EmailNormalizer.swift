import Foundation

// MARK: - NormalizedEmail

struct NormalizedEmail: Sendable {
    var fromName: String
    var fromAddress: String
    var fromDomain: String
    var replyToAddress: String?
    var replyToDomain: String?
    var returnPathDomain: String?
    var spfResult: AuthResult
    var dkimResult: AuthResult
    var dmarcResult: AuthResult
    var subject: String
    var textBody: String
    var htmlBody: String?
    var urls: [ExtractedURL]
    var attachments: [ExtractedAttachment]
    var isReply: Bool
    var threadParticipants: [String]
}

// MARK: - ExtractedURL

struct ExtractedURL: Sendable {
    var displayText: String
    var rawURL: String
    var normalizedURL: String
    var domain: String
    var path: String
    var isShortener: Bool
    var containsIP: Bool
    var isPunycode: Bool
}

// MARK: - ExtractedAttachment

struct ExtractedAttachment: Sendable {
    var filename: String
    var mimeType: String
    var sizeBytes: Int
}

// MARK: - AuthResults

struct AuthResults: Sendable {
    var spf: AuthResult
    var dkim: AuthResult
    var dmarc: AuthResult
}

// MARK: - EmailNormalizer

enum EmailNormalizer {

    // MARK: - Shortener Domains

    private static let shortenerDomains: Set<String> = [
        "bit.ly", "t.co", "tinyurl.com", "goo.gl", "ow.ly",
        "is.gd", "buff.ly", "rebrand.ly", "cutt.ly", "shorturl.at"
    ]

    // MARK: - Regex Patterns

    private static let ipPattern = try? NSRegularExpression(
        pattern: #"^\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}$"#
    )
    private static let hrefPattern = try? NSRegularExpression(
        pattern: #"href="([^"]+)""#,
        options: .caseInsensitive
    )
    private static let anchorPattern = try? NSRegularExpression(
        pattern: #"<a[^>]+href="([^"]+)"[^>]*>(.*?)</a>"#,
        options: [.caseInsensitive, .dotMatchesLineSeparators]
    )
    private static let plainURLPattern = try? NSRegularExpression(
        pattern: #"https?://[^\s<>\"']+"#,
        options: .caseInsensitive
    )
    private static let stripTagsPattern = try? NSRegularExpression(
        pattern: #"<[^>]+>"#
    )

    // MARK: - Parse Authentication-Results Header

    static func parseAuthResults(_ header: String) -> AuthResults {
        return AuthResults(
            spf: parseAuthValue(for: "spf", in: header),
            dkim: parseAuthValue(for: "dkim", in: header),
            dmarc: parseAuthValue(for: "dmarc", in: header)
        )
    }

    private static func parseAuthValue(for key: String, in header: String) -> AuthResult {
        guard !header.isEmpty else { return .unknown }
        guard let regex = try? NSRegularExpression(
            pattern: #"\b"# + key + #"=(pass|fail|neutral|none)\b"#,
            options: .caseInsensitive
        ) else { return .unknown }
        let range = NSRange(header.startIndex..., in: header)
        guard let match = regex.firstMatch(in: header, range: range),
              let valueRange = Range(match.range(at: 1), in: header) else {
            return .unknown
        }
        return AuthResult(rawValue: String(header[valueRange]).lowercased()) ?? .unknown
    }

    // MARK: - Extract URLs

    static func extractURLs(html: String?, plainText: String) -> [ExtractedURL] {
        var seen = Set<String>()
        var results: [ExtractedURL] = []

        // Extract from HTML anchor tags first (preserves display text)
        if let html = html, !html.isEmpty {
            let nsHTML = html as NSString
            let fullRange = NSRange(location: 0, length: nsHTML.length)
            anchorPattern?.enumerateMatches(in: html, range: fullRange) { match, _, _ in
                guard let match = match,
                      let urlRange = Range(match.range(at: 1), in: html),
                      let textRange = Range(match.range(at: 2), in: html) else { return }
                let rawURL = String(html[urlRange])
                let rawDisplayText = String(html[textRange])
                // Strip any nested HTML tags from display text
                let displayText = stripTags(rawDisplayText)
                let normalized = normalizeURL(rawURL)
                guard !seen.contains(normalized) else { return }
                seen.insert(normalized)
                if let extracted = makeExtractedURL(rawURL: rawURL, normalized: normalized, displayText: displayText) {
                    results.append(extracted)
                }
            }
        }

        // Extract from plain text
        let nsText = plainText as NSString
        let textRange = NSRange(location: 0, length: nsText.length)
        plainURLPattern?.enumerateMatches(in: plainText, range: textRange) { match, _, _ in
            guard let match = match,
                  let range = Range(match.range, in: plainText) else { return }
            let rawURL = String(plainText[range])
            let normalized = normalizeURL(rawURL)
            guard !seen.contains(normalized) else { return }
            seen.insert(normalized)
            if let extracted = makeExtractedURL(rawURL: rawURL, normalized: normalized, displayText: "") {
                results.append(extracted)
            }
        }

        return results
    }

    // MARK: - Domain Extraction

    static func extractDomain(from email: String) -> String? {
        let parts = email.split(separator: "@")
        guard parts.count == 2 else { return nil }
        return String(parts[1]).lowercased()
    }

    // MARK: - Full Normalization

    static func normalize(message: EmailMessage, rawHeaders: [String: String]) -> NormalizedEmail {
        let authHeader = rawHeaders.first(where: { $0.key.lowercased() == "authentication-results" })?.value ?? ""
        let authResults = parseAuthResults(authHeader)

        let returnPath = rawHeaders.first(where: { $0.key.lowercased() == "return-path" })?.value ?? ""
        let returnPathEmail = returnPath.trimmingCharacters(in: CharacterSet(charactersIn: "<> "))
        let returnPathDomain = extractDomain(from: returnPathEmail)

        let replyTo = rawHeaders.first(where: { $0.key.lowercased() == "reply-to" })?.value
        let replyToDomain: String?
        if let replyTo = replyTo {
            replyToDomain = extractDomain(from: replyTo.trimmingCharacters(in: CharacterSet(charactersIn: "<> ")))
        } else {
            replyToDomain = nil
        }

        let fromDomain = extractDomain(from: message.fromAddress) ?? ""

        let htmlBody = message.bodyHTML.isEmpty ? nil : message.bodyHTML
        let urls = extractURLs(html: htmlBody, plainText: message.bodyText)

        let subject = message.subject
        let isReply = subject.lowercased().hasPrefix("re:") || subject.lowercased().hasPrefix("re: ")

        return NormalizedEmail(
            fromName: message.fromName,
            fromAddress: message.fromAddress,
            fromDomain: fromDomain,
            replyToAddress: replyTo,
            replyToDomain: replyToDomain,
            returnPathDomain: returnPathDomain,
            spfResult: authResults.spf,
            dkimResult: authResults.dkim,
            dmarcResult: authResults.dmarc,
            subject: subject,
            textBody: message.bodyText,
            htmlBody: htmlBody,
            urls: urls,
            attachments: [],
            isReply: isReply,
            threadParticipants: message.toAddresses
        )
    }

    // MARK: - Private Helpers

    private static func normalizeURL(_ raw: String) -> String {
        guard var components = URLComponents(string: raw) else { return raw.lowercased() }
        components.query = nil
        components.fragment = nil
        let scheme = (components.scheme ?? "").lowercased()
        let host = (components.host ?? "").lowercased()
        let path = components.path
        return "\(scheme)://\(host)\(path)"
    }

    private static func makeExtractedURL(rawURL: String, normalized: String, displayText: String) -> ExtractedURL? {
        guard let components = URLComponents(string: rawURL) else { return nil }
        let host = (components.host ?? "").lowercased()
        let path = components.path.isEmpty ? "/" : components.path
        // Remove query string from path for display
        let pathOnly = path.components(separatedBy: "?").first ?? path

        let containsIP = isIPAddress(host)
        // URLComponents.host decodes punycode to unicode, so check the raw URL
        let rawHost = rawURL.lowercased().replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "http://", with: "").components(separatedBy: "/").first ?? ""
        let isPunycode = rawHost.hasPrefix("xn--") || rawHost.contains(".xn--")
        let isShortener = shortenerDomains.contains(host)

        return ExtractedURL(
            displayText: displayText,
            rawURL: rawURL,
            normalizedURL: normalized,
            domain: host,
            path: pathOnly,
            isShortener: isShortener,
            containsIP: containsIP,
            isPunycode: isPunycode
        )
    }

    private static func isIPAddress(_ host: String) -> Bool {
        let nsHost = host as NSString
        let range = NSRange(location: 0, length: nsHost.length)
        return ipPattern?.firstMatch(in: host, range: range) != nil
    }

    private static func stripTags(_ html: String) -> String {
        guard let pattern = stripTagsPattern else { return html }
        let nsHTML = html as NSString
        let range = NSRange(location: 0, length: nsHTML.length)
        return pattern.stringByReplacingMatches(in: html, range: range, withTemplate: "")
    }
}
