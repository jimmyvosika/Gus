import Foundation

struct RuleTemplate: Identifiable {
    let id = UUID()
    let name: String
    let description: String
    let rules: [RuleTemplateDef]
}

struct RuleTemplateDef: Identifiable {
    let id = UUID()
    let name: String
    let toolPattern: String
    let commandPattern: String
    let pathPattern: String
    let riskLevel: RiskLevel
    let action: PolicyAction
    let priority: Int
}

struct RuleTemplateProvider {
    static let templates: [RuleTemplate] = [
        RuleTemplate(
            name: "Swift / Xcode",
            description: "Rules for Swift and Xcode projects",
            rules: [
                RuleTemplateDef(name: "Allow reads", toolPattern: "Read|Glob|Grep|LS", commandPattern: "", pathPattern: "", riskLevel: .low, action: .approve, priority: 100),
                RuleTemplateDef(name: "Allow xcodebuild/xcodegen", toolPattern: "Bash", commandPattern: "^(xcodebuild|xcodegen)", pathPattern: "", riskLevel: .low, action: .approve, priority: 90),
                RuleTemplateDef(name: "Allow swift build/test", toolPattern: "Bash", commandPattern: "^swift (build|test|package)", pathPattern: "", riskLevel: .low, action: .approve, priority: 85),
                RuleTemplateDef(name: "Deny rm -rf", toolPattern: "Bash", commandPattern: "rm -rf", pathPattern: "", riskLevel: .high, action: .deny, priority: 200),
                RuleTemplateDef(name: "Deny credential access", toolPattern: "*", commandPattern: "", pathPattern: ".*\\.(env|pem|key|secret)$", riskLevel: .critical, action: .deny, priority: 200),
            ]
        ),
        RuleTemplate(
            name: "Node.js",
            description: "Rules for Node.js and npm projects",
            rules: [
                RuleTemplateDef(name: "Allow reads", toolPattern: "Read|Glob|Grep|LS", commandPattern: "", pathPattern: "", riskLevel: .low, action: .approve, priority: 100),
                RuleTemplateDef(name: "Allow npm test/build/lint", toolPattern: "Bash", commandPattern: "^npm (test|run test|run build|run lint)", pathPattern: "", riskLevel: .low, action: .approve, priority: 90),
                RuleTemplateDef(name: "Ask on npm install", toolPattern: "Bash", commandPattern: "^npm install", pathPattern: "", riskLevel: .medium, action: .ask, priority: 70),
                RuleTemplateDef(name: "Deny npm publish", toolPattern: "Bash", commandPattern: "^npm publish", pathPattern: "", riskLevel: .high, action: .deny, priority: 200),
                RuleTemplateDef(name: "Deny credential access", toolPattern: "*", commandPattern: "", pathPattern: ".*\\.(env|pem|key|secret)$", riskLevel: .critical, action: .deny, priority: 200),
            ]
        ),
        RuleTemplate(
            name: "Python",
            description: "Rules for Python projects",
            rules: [
                RuleTemplateDef(name: "Allow reads", toolPattern: "Read|Glob|Grep|LS", commandPattern: "", pathPattern: "", riskLevel: .low, action: .approve, priority: 100),
                RuleTemplateDef(name: "Allow pytest", toolPattern: "Bash", commandPattern: "^(pytest|python -m pytest)", pathPattern: "", riskLevel: .low, action: .approve, priority: 90),
                RuleTemplateDef(name: "Allow pip list/show", toolPattern: "Bash", commandPattern: "^pip (list|show|freeze)", pathPattern: "", riskLevel: .low, action: .approve, priority: 85),
                RuleTemplateDef(name: "Ask on pip install", toolPattern: "Bash", commandPattern: "^pip install", pathPattern: "", riskLevel: .medium, action: .ask, priority: 70),
                RuleTemplateDef(name: "Deny credential access", toolPattern: "*", commandPattern: "", pathPattern: ".*\\.(env|pem|key|secret)$", riskLevel: .critical, action: .deny, priority: 200),
            ]
        ),
        RuleTemplate(
            name: "General Safety",
            description: "Universal safety rules for any project",
            rules: [
                RuleTemplateDef(name: "Deny credential access", toolPattern: "*", commandPattern: "", pathPattern: ".*\\.(env|pem|key|secret)$", riskLevel: .critical, action: .deny, priority: 200),
                RuleTemplateDef(name: "Deny sudo", toolPattern: "Bash", commandPattern: "^sudo", pathPattern: "", riskLevel: .critical, action: .deny, priority: 200),
                RuleTemplateDef(name: "Deny force-push", toolPattern: "Bash", commandPattern: "git push (--force|-f)", pathPattern: "", riskLevel: .high, action: .deny, priority: 190),
                RuleTemplateDef(name: "Ask on all deletes", toolPattern: "Bash", commandPattern: "^rm ", pathPattern: "", riskLevel: .medium, action: .ask, priority: 80),
            ]
        ),
    ]
}
