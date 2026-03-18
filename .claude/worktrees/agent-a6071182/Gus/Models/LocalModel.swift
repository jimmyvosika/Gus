import Foundation

/// A curated entry in the local model catalog.
///
/// Hardcoded list of recommended models organized by quality tier.
struct ModelCatalogEntry: Identifiable, Sendable {
    let id: String          // Ollama model tag, e.g. "llama3.2:3b"
    let name: String        // Human-readable name
    let tier: Tier
    let sizeGB: Double      // Approximate download size
    let description: String
    let bestFor: String     // Short description of ideal use cases

    enum Tier: String, CaseIterable, Sendable {
        case good = "Good"
        case better = "Better"
        case best = "Best"

        var icon: String {
            switch self {
            case .good: return "star"
            case .better: return "star.leadinghalf.filled"
            case .best: return "star.fill"
            }
        }
    }
}

// MARK: - Curated Catalog

extension ModelCatalogEntry {
    /// Hardcoded catalog of recommended local models.
    static let catalog: [ModelCatalogEntry] = [
        // Good tier — small, fast, lower quality
        ModelCatalogEntry(
            id: "llama3.2:1b",
            name: "Llama 3.2 1B",
            tier: .good,
            sizeGB: 0.7,
            description: "Meta's smallest Llama — ultra-fast for simple tasks",
            bestFor: "Quick classification, yes/no, short extraction"
        ),
        ModelCatalogEntry(
            id: "phi4-mini",
            name: "Phi-4 Mini",
            tier: .good,
            sizeGB: 2.3,
            description: "Microsoft's compact model with strong reasoning",
            bestFor: "Code generation, math, concise Q&A"
        ),
        ModelCatalogEntry(
            id: "gemma3:4b",
            name: "Gemma 3 4B",
            tier: .good,
            sizeGB: 2.8,
            description: "Google's efficient small model",
            bestFor: "Summarization, classification, short text generation"
        ),

        // Better tier — mid-size, good balance
        ModelCatalogEntry(
            id: "llama3.2:3b",
            name: "Llama 3.2 3B",
            tier: .better,
            sizeGB: 2.0,
            description: "Meta's versatile mid-range model",
            bestFor: "General tasks, summaries, structured output"
        ),
        ModelCatalogEntry(
            id: "mistral:7b",
            name: "Mistral 7B",
            tier: .better,
            sizeGB: 4.1,
            description: "Mistral AI's popular 7B — fast and capable",
            bestFor: "Writing, analysis, code review"
        ),
        ModelCatalogEntry(
            id: "gemma3:12b",
            name: "Gemma 3 12B",
            tier: .better,
            sizeGB: 7.8,
            description: "Google's larger model with strong performance",
            bestFor: "Complex reasoning, long-form writing, analysis"
        ),

        // Best tier — large, highest quality
        ModelCatalogEntry(
            id: "llama3.1:8b",
            name: "Llama 3.1 8B",
            tier: .best,
            sizeGB: 4.7,
            description: "Meta's flagship 8B — excellent all-around performance",
            bestFor: "Complex tasks, detailed writing, multi-step reasoning"
        ),
        ModelCatalogEntry(
            id: "deepseek-r1:8b",
            name: "DeepSeek R1 8B",
            tier: .best,
            sizeGB: 4.9,
            description: "DeepSeek's reasoning model — strong at structured tasks",
            bestFor: "Code, analysis, step-by-step reasoning, JSON output"
        ),
    ]

    /// Group catalog entries by tier.
    static var catalogByTier: [(tier: Tier, models: [ModelCatalogEntry])] {
        Tier.allCases.compactMap { tier in
            let models = catalog.filter { $0.tier == tier }
            return models.isEmpty ? nil : (tier: tier, models: models)
        }
    }
}

// MARK: - BitNet Catalog

struct BitNetCatalogEntry: Identifiable, Sendable {
    let id: String              // HuggingFace repo ID (e.g., "microsoft/BitNet-b1.58-2B-4T-gguf")
    let name: String            // Human-readable name
    let parameterCount: String  // e.g., "2.4B"
    let sizeGB: Double          // Approximate download size
    let description: String
    let bestFor: String
    let quantization: String    // e.g., "i2_s"
}

struct InstalledBitNetModel: Identifiable, Sendable {
    let id: String              // matches BitNetCatalogEntry.id
    let name: String
    let path: String            // path to .gguf file on disk
    let sizeBytes: Int64

    var sizeGB: Double {
        Double(sizeBytes) / 1_073_741_824
    }

    var displaySize: String {
        if sizeGB >= 1.0 {
            return String(format: "%.1f GB", sizeGB)
        } else {
            return String(format: "%.0f MB", sizeGB * 1024)
        }
    }
}

extension BitNetCatalogEntry {
    static let catalog: [BitNetCatalogEntry] = [
        BitNetCatalogEntry(
            id: "microsoft/BitNet-b1.58-2B-4T-gguf",
            name: "BitNet b1.58 2B",
            parameterCount: "2.4B",
            sizeGB: 0.7,
            description: "Microsoft's 1-bit LLM — runs on CPU at human reading speed with dramatically lower energy use.",
            bestFor: "Fast local inference, simple tasks, classification, routing",
            quantization: "i2_s"
        )
    ]
}
