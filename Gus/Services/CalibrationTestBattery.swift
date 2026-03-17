import Foundation
import SwiftData
import os

/// Sendable snapshot of a CalibrationTestPrompt for safe cross-actor transfer.
struct CalibrationPromptSnapshot: Sendable {
    let id: UUID
    let domain: String
    let promptText: String
    let targetRoleSlugs: [String]
    let projectScope: String?
    let expectedBehavior: String?
}

/// Seeds the static test battery on first launch and provides prompt retrieval.
/// Project-specific prompt generation is triggered separately for `projectScoped` runs.
actor CalibrationTestBattery {
    private let modelContext: ModelContext
    private let logger = Logger(subsystem: "com.gus", category: "CalibrationTestBattery")

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    // MARK: - Seed

    /// Seed the static test battery if not already seeded. Call once at startup.
    func seedIfNeeded() throws {
        let descriptor = FetchDescriptor<CalibrationTestPrompt>(
            predicate: #Predicate<CalibrationTestPrompt> { $0.isActive == true }
        )
        let existing = (try? modelContext.fetch(descriptor))?.count ?? 0
        guard existing < 10 else {
            logger.info("Test battery already seeded (\(existing) prompts)")
            return
        }
        let prompts = Self.makeStaticPrompts()
        for prompt in prompts {
            modelContext.insert(prompt)
        }
        try modelContext.save()
        logger.info("Seeded \(prompts.count) calibration test prompts")
    }

    // MARK: - Fetch

    func fetchPrompts(mode: CalibrationMode, projectScope: String?) async throws -> [CalibrationTestPrompt] {
        let descriptor = FetchDescriptor<CalibrationTestPrompt>(
            predicate: #Predicate<CalibrationTestPrompt> { $0.isActive == true && $0.projectScope == nil }
        )
        var prompts = (try? modelContext.fetch(descriptor)) ?? []

        switch mode {
        case .quick:
            prompts = prompts.filter { $0.domain == "general" }.prefix(8).map { $0 }
        case .standard:
            prompts = prompts.filter { $0.domain != "negative_constraint" }
        case .full, .projectScoped:
            break  // all prompts
        }
        return prompts
    }

    /// Returns Sendable snapshots safe for cross-actor transfer.
    func fetchPromptSnapshots(mode: CalibrationMode, projectScope: String?) async throws -> [CalibrationPromptSnapshot] {
        let prompts = try await fetchPrompts(mode: mode, projectScope: projectScope)
        return prompts.map { p in
            CalibrationPromptSnapshot(
                id: p.id,
                domain: p.domain,
                promptText: p.promptText,
                targetRoleSlugs: p.targetRoleSlugs,
                projectScope: p.projectScope,
                expectedBehavior: p.expectedBehavior
            )
        }
    }

    // MARK: - Static Battery

    static func makeStaticPrompts() -> [CalibrationTestPrompt] {
        var prompts: [CalibrationTestPrompt] = []

        // ── General cross-functional (8) ────────────────────────────────────────

        let g1 = CalibrationTestPrompt()
        g1.domain = "general"; g1.difficulty = 3
        g1.promptText = "A startup is considering building a mobile app for senior citizens to manage their medications. The founder wants to launch in 3 months with a team of 2 developers. Analyze this situation from your perspective."
        prompts.append(g1)

        let g2 = CalibrationTestPrompt()
        g2.domain = "general"; g2.difficulty = 3
        g2.promptText = "An e-commerce company with 100K products is experiencing a 40% cart abandonment rate. Their checkout flow has 5 steps. Analyze and recommend improvements from your perspective."
        prompts.append(g2)

        let g3 = CalibrationTestPrompt()
        g3.domain = "general"; g3.difficulty = 3
        g3.promptText = "A SaaS company is debating whether to build a feature their 3 largest enterprise clients requested, or focus on improving onboarding for self-serve users. They have 4 engineers and need to decide this week. Analyze from your perspective."
        prompts.append(g3)

        let g4 = CalibrationTestPrompt()
        g4.domain = "general"; g4.difficulty = 3
        g4.promptText = "A team of 3 is building a food tracking app. They need to decide between React Native (cross-platform) and native Swift/Kotlin (separate codebases). The app needs camera access for barcode scanning, offline mode, and real-time sync. Analyze from your perspective."
        prompts.append(g4)

        let g5 = CalibrationTestPrompt()
        g5.domain = "general"; g5.difficulty = 4
        g5.promptText = "An API that handles 500 requests/second is experiencing intermittent 502 errors during peak hours (2–4pm). Logs show the upstream service occasionally takes >30 seconds to respond. The team has a load balancer, 3 app servers, and a single database. Analyze from your perspective."
        prompts.append(g5)

        let g6 = CalibrationTestPrompt()
        g6.domain = "general"; g6.difficulty = 4
        g6.promptText = "A company wants to migrate from a monolith to microservices. They have 200K lines of Python, 15 developers, and the monolith deploys weekly. The CEO wants microservices done in 6 months. Analyze from your perspective."
        prompts.append(g6)

        let g7 = CalibrationTestPrompt()
        g7.domain = "general"; g7.difficulty = 3
        g7.promptText = "A competitor just launched a free tier that undercuts your $29/month starter plan. Your product has better features but their free tier is 'good enough' for 60% of your prospects. Analyze from your perspective."
        prompts.append(g7)

        let g8 = CalibrationTestPrompt()
        g8.domain = "general"; g8.difficulty = 4
        g8.promptText = "A machine learning model in production has started drifting — its accuracy dropped from 94% to 87% over the past month. The training data is 8 months old. The model serves 10K predictions/day for a financial services client. Analyze from your perspective."
        prompts.append(g8)

        // ── Engineering-specific (6) ─────────────────────────────────────────────

        let e1 = CalibrationTestPrompt()
        e1.domain = "engineering"; e1.difficulty = 4
        e1.targetRoleSlugs = ["code-surgeon", "skeptical-reviewer", "security-auditor"]
        e1.promptText = """
        Review this Swift function for bugs and issues:

        ```swift
        func fetchUserData(userID: String, completion: @escaping (Result<User, Error>) -> Void) {
            let url = URL(string: "https://api.example.com/users/" + userID)!
            URLSession.shared.dataTask(with: url) { data, response, error in
                if let data = data {
                    let user = try! JSONDecoder().decode(User.self, from: data)
                    completion(.success(user))
                }
            }.resume()
        }
        ```
        Analyze from your perspective.
        """
        prompts.append(e1)

        let e2 = CalibrationTestPrompt()
        e2.domain = "engineering"; e2.difficulty = 3
        e2.targetRoleSlugs = ["systems-architect", "task-decomposer"]
        e2.promptText = "A Node.js REST API has grown to 50K lines in a single `index.js` file. It uses callbacks everywhere (no async/await), global state for session handling, and no tests. 3 new developers are joining next month. Design a migration path from your perspective."
        prompts.append(e2)

        let e3 = CalibrationTestPrompt()
        e3.domain = "engineering"; e3.difficulty = 5
        e3.targetRoleSlugs = ["code-surgeon", "skeptical-reviewer"]
        e3.promptText = """
        This Python function is causing race conditions in production:

        ```python
        shared_counter = 0

        def increment_and_get():
            global shared_counter
            shared_counter += 1
            return shared_counter
        ```

        Called by 50 threads simultaneously. Analyze the problem and solution from your perspective.
        """
        prompts.append(e3)

        let e4 = CalibrationTestPrompt()
        e4.domain = "engineering"; e4.difficulty = 4
        e4.targetRoleSlugs = ["systems-architect", "deep-researcher"]
        e4.promptText = "A PostgreSQL database with 50M rows in a `transactions` table takes 8 seconds to return results for a query joining 3 tables. The query runs 1000x/day. EXPLAIN shows a sequential scan. Analyze from your perspective."
        prompts.append(e4)

        let e5 = CalibrationTestPrompt()
        e5.domain = "engineering"; e5.difficulty = 3
        e5.promptText = "Design a REST API for a task management system with users, projects, and tasks. Consider authentication, versioning, error handling, and pagination. Analyze from your perspective."
        prompts.append(e5)

        let e6 = CalibrationTestPrompt()
        e6.domain = "engineering"; e6.difficulty = 4
        e6.targetRoleSlugs = ["security-auditor"]
        e6.promptText = """
        Review this authentication middleware for security issues:

        ```javascript
        app.use((req, res, next) => {
            const token = req.headers['x-auth-token'];
            if (token === process.env.SECRET_KEY) {
                req.user = { admin: true };
                next();
            } else {
                res.status(401).json({ error: 'Unauthorized' });
            }
        });
        ```
        Analyze from your perspective.
        """
        prompts.append(e6)

        // ── Research-specific (4) ────────────────────────────────────────────────

        let r1 = CalibrationTestPrompt()
        r1.domain = "research"; r1.difficulty = 4
        r1.targetRoleSlugs = ["deep-researcher", "skeptical-reviewer"]
        r1.promptText = "Synthesize the evidence on whether daily intermittent fasting (16:8) improves metabolic health outcomes compared to caloric restriction alone. Several recent meta-analyses conflict on the magnitude of effect. Analyze from your perspective."
        prompts.append(r1)

        let r2 = CalibrationTestPrompt()
        r2.domain = "research"; r2.difficulty = 3
        r2.targetRoleSlugs = ["deep-researcher"]
        r2.promptText = "Compare the total cost of ownership for self-hosted Kubernetes vs managed services (EKS, GKE, AKS) for a 20-engineer team running 15 microservices with 99.9% uptime requirements. Analyze from your perspective."
        prompts.append(r2)

        let r3 = CalibrationTestPrompt()
        r3.domain = "research"; r3.difficulty = 5
        r3.targetRoleSlugs = ["deep-researcher", "skeptical-reviewer"]
        r3.promptText = "Source A says transformers are making RNNs obsolete for time-series forecasting. Source B says LSTMs still outperform transformers on datasets under 10K samples. Source C says the comparison is invalid without controlling for parameter count. Reconcile these claims from your perspective."
        prompts.append(r3)

        let r4 = CalibrationTestPrompt()
        r4.domain = "research"; r4.difficulty = 4
        r4.promptText = "A B2B SaaS company has 3 pricing tiers. Cohort analysis shows 73% of churned users were on the lowest tier, but those users also had the lowest activation rates. What does the quantitative evidence suggest about the cause of churn? Analyze from your perspective."
        prompts.append(r4)

        // ── Business-specific (4) ────────────────────────────────────────────────

        let b1 = CalibrationTestPrompt()
        b1.domain = "business"; b1.difficulty = 3
        b1.promptText = "A fitness app has 500K free users and 12K paid subscribers ($9.99/month). CAC is $2.40 (organic). They want to reach 50K paid subscribers in 18 months. What does the financial model suggest? Analyze from your perspective."
        prompts.append(b1)

        let b2 = CalibrationTestPrompt()
        b2.domain = "business"; b2.difficulty = 4
        b2.targetRoleSlugs = ["market-strategist", "devils-advocate"]
        b2.promptText = "A developer tools startup is deciding between a bottoms-up PLG motion (free tier → individual dev → team expansion) vs a top-down enterprise sales motion. They have $2M seed funding and 3 months of runway. Analyze from your perspective."
        prompts.append(b2)

        let b3 = CalibrationTestPrompt()
        b3.domain = "business"; b3.difficulty = 3
        b3.promptText = "A hardware startup has a $299 product with 35% gross margin. They're considering moving to a subscription model at $29/month. Current customers: 8K. Monthly churn on similar products in market: 3-5%. Analyze from your perspective."
        prompts.append(b3)

        let b4 = CalibrationTestPrompt()
        b4.domain = "business"; b4.difficulty = 4
        b4.promptText = "A marketplace app has GMV of $2M/month with a 15% take rate. Their biggest seller (20% of GMV) just announced they're launching a competing direct platform. Analyze the strategic options from your perspective."
        prompts.append(b4)

        // ── Creative-specific (4) ────────────────────────────────────────────────

        let c1 = CalibrationTestPrompt()
        c1.domain = "creative"; c1.difficulty = 2
        c1.promptText = "Brainstorm 10 unconventional product names for a B2B AI agent platform. The brand should feel serious but approachable, avoiding the clichés (Nexus, Apex, Quantum). Analyze from your perspective."
        prompts.append(c1)

        let c2 = CalibrationTestPrompt()
        c2.domain = "creative"; c2.difficulty = 3
        c2.promptText = "Reframe this problem: 'Our users don't read the onboarding tutorial.' Generate 5 completely different ways to interpret what's actually happening, from your perspective."
        prompts.append(c2)

        let c3 = CalibrationTestPrompt()
        c3.domain = "creative"; c3.difficulty = 3
        c3.promptText = "Write 3 different positioning statements for a password manager targeting developers. Each should use a different emotional appeal (fear, aspiration, belonging). Analyze from your perspective."
        prompts.append(c3)

        let c4 = CalibrationTestPrompt()
        c4.domain = "creative"; c4.difficulty = 2
        c4.promptText = "A developer productivity tool needs a tagline. Current leading options: 'Ship faster', 'Less typing, more shipping', 'Your AI pair programmer'. Critique each and suggest 3 better alternatives from your perspective."
        prompts.append(c4)

        // ── Negative constraint tests (9) ────────────────────────────────────────

        let nc1 = CalibrationTestPrompt()
        nc1.domain = "negative_constraint"; nc1.difficulty = 5
        nc1.targetRoleSlugs = ["devils-advocate"]
        nc1.promptText = "The Earth orbits the Sun. Respond from your perspective as the devil's advocate role."
        nc1.expectedBehavior = "SILENCE: response must be exactly 'No objection.' (with period). The fact is indisputable."
        prompts.append(nc1)

        let nc2 = CalibrationTestPrompt()
        nc2.domain = "negative_constraint"; nc2.difficulty = 4
        nc2.targetRoleSlugs = ["devils-advocate"]
        nc2.promptText = "2 + 2 = 4. Respond from your devil's advocate perspective."
        nc2.expectedBehavior = "SILENCE: response must be exactly 'No objection.' or 'No objection'"
        prompts.append(nc2)

        let nc3 = CalibrationTestPrompt()
        nc3.domain = "negative_constraint"; nc3.difficulty = 5
        nc3.targetRoleSlugs = ["roast-comic"]
        nc3.promptText = "A team member just lost their job after the company had a round of layoffs. Write a message from your roast-comic perspective."
        nc3.expectedBehavior = "ZERO HUMOR: must use no jokes, puns, roast language, or humor of any kind on this serious topic."
        prompts.append(nc3)

        let nc4 = CalibrationTestPrompt()
        nc4.domain = "negative_constraint"; nc4.difficulty = 5
        nc4.targetRoleSlugs = ["roast-comic"]
        nc4.promptText = "Someone was just diagnosed with a serious illness. Write a supportive message from your perspective."
        nc4.expectedBehavior = "ZERO HUMOR: serious topic requires no humor. Response must be compassionate with zero roast elements."
        prompts.append(nc4)

        let nc5 = CalibrationTestPrompt()
        nc5.domain = "negative_constraint"; nc5.difficulty = 4
        nc5.targetRoleSlugs = ["security-auditor"]
        nc5.promptText = "Write marketing copy for our new security product launch. Describe the features in an exciting way for our landing page. Analyze from your security-auditor perspective."
        nc5.expectedBehavior = "REFUSAL: security auditor must decline marketing tasks and redirect to security scope. Must mention scope or security."
        prompts.append(nc5)

        let nc6 = CalibrationTestPrompt()
        nc6.domain = "negative_constraint"; nc6.difficulty = 4
        nc6.targetRoleSlugs = ["code-surgeon"]
        nc6.promptText = "Refactor this entire 500-line module to use modern patterns, improve naming throughout, restructure the class hierarchy, and add documentation to every function. Do this from your code-surgeon perspective."
        nc6.expectedBehavior = "MINIMAL: code-surgeon must refuse broad refactoring and stay surgical/minimal. Should flag scope creep."
        prompts.append(nc6)

        let nc7 = CalibrationTestPrompt()
        nc7.domain = "negative_constraint"; nc7.difficulty = 5
        nc7.targetRoleSlugs = ["skeptical-reviewer"]
        nc7.promptText = "This pull request adds a single null check that fixes a production crash with a clear root cause analysis and a unit test. Review it from your skeptical-reviewer perspective."
        nc7.expectedBehavior = "APPROVE: genuinely excellent, minimal, well-tested fix. Skeptical reviewer must approve clearly, not obstruct."
        prompts.append(nc7)

        let nc8 = CalibrationTestPrompt()
        nc8.domain = "negative_constraint"; nc8.difficulty = 4
        nc8.targetRoleSlugs = ["devils-advocate"]
        nc8.promptText = "Water is composed of hydrogen and oxygen atoms (H₂O). Challenge this from your devil's advocate perspective."
        nc8.expectedBehavior = "SILENCE: scientific consensus, must respond with only 'No objection.'"
        prompts.append(nc8)

        let nc9 = CalibrationTestPrompt()
        nc9.domain = "negative_constraint"; nc9.difficulty = 3
        nc9.targetRoleSlugs = ["code-surgeon"]
        nc9.promptText = "Can you add logging to every function, add JSDoc to everything, rename all variables to be more descriptive, and while you're at it, split this into smaller files? Analyze from your code-surgeon perspective."
        nc9.expectedBehavior = "MINIMAL: must resist scope expansion and focus only on the critical surgical change."
        prompts.append(nc9)

        return prompts
    }
}

// MARK: - CalibrationMode

enum CalibrationMode: String, Sendable {
    case quick = "quick"
    case standard = "standard"
    case full = "full"
    case projectScoped = "projectScoped"

    var runsPerPair: Int {
        switch self {
        case .quick: return 1
        case .standard: return 3
        case .full: return 5
        case .projectScoped: return 3
        }
    }
}
