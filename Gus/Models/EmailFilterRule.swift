import Foundation
import SwiftData

@Model
final class EmailFilterRule {
    var id: UUID = UUID()
    var accountID: UUID?
    var name: String = ""
    /// SQL LIKE pattern for from address (% = any chars, _ = single char)
    var fromPattern: String = ""
    /// SQL LIKE pattern for subject
    var subjectPattern: String = ""
    /// SQL LIKE pattern for body text
    var bodyPattern: String = ""
    /// Exact domain match (e.g. "example.com")
    var senderDomain: String = ""
    var actionRaw: String = EmailFilterAction.archive.rawValue
    /// Target label or folder name for label/move actions
    var targetLabel: String = ""
    var isActive: Bool = true
    /// Lower priority number = evaluated first
    var priority: Int = 100
    var createdAt: Date = Date()
    var ruleScopeRaw: String = "singleAccount"

    var action: EmailFilterAction {
        get { EmailFilterAction(rawValue: actionRaw) ?? .archive }
        set { actionRaw = newValue.rawValue }
    }

    var ruleScope: String {
        get { ruleScopeRaw }
        set { ruleScopeRaw = newValue }
    }

    /// Evaluate whether an email matches this rule using SQL LIKE semantics.
    /// All non-empty patterns must match (AND logic).
    func matches(from: String, subject: String, body: String) -> Bool {
        if !fromPattern.isEmpty && !likeMatch(from.lowercased(), pattern: fromPattern.lowercased()) {
            return false
        }
        if !subjectPattern.isEmpty && !likeMatch(subject.lowercased(), pattern: subjectPattern.lowercased()) {
            return false
        }
        if !bodyPattern.isEmpty && !likeMatch(body.lowercased(), pattern: bodyPattern.lowercased()) {
            return false
        }
        if !senderDomain.isEmpty {
            let domain = from.components(separatedBy: "@").last?.lowercased() ?? ""
            if domain != senderDomain.lowercased() {
                return false
            }
        }
        return true
    }

    init(name: String, action: EmailFilterAction = .archive) {
        self.id = UUID()
        self.name = name
        self.actionRaw = action.rawValue
        self.createdAt = Date()
    }
}

// MARK: - SQL LIKE Pattern Matching

/// Matches a string against a SQL LIKE pattern.
/// `%` matches any sequence of characters (including empty).
/// `_` matches exactly one character.
func likeMatch(_ string: String, pattern: String) -> Bool {
    let s = Array(string)
    let p = Array(pattern)
    let sLen = s.count
    let pLen = p.count

    // dp[i][j] = true if s[0..<i] matches p[0..<j]
    var dp = Array(repeating: Array(repeating: false, count: pLen + 1), count: sLen + 1)
    dp[0][0] = true

    // Handle leading % patterns
    for j in 0..<pLen {
        if p[j] == Character("%") {
            dp[0][j + 1] = dp[0][j]
        }
    }

    for i in 0..<sLen {
        for j in 0..<pLen {
            let pc = p[j]
            if pc == Character("%") {
                dp[i + 1][j + 1] = dp[i][j + 1] || dp[i + 1][j]
            } else if pc == Character("_") || pc == s[i] {
                dp[i + 1][j + 1] = dp[i][j]
            }
        }
    }

    return dp[sLen][pLen]
}
