import Foundation

/// One tokenized SFT training example: token IDs for the fully rendered chat
/// conversation, plus where the prompt ends (loss is computed only on the
/// teacher's tokens — see `CrossEntropy`).
public struct SFTExample: Sendable, Codable, Equatable {
    public var tokenIDs: [Int]
    public var promptLength: Int

    public init(tokenIDs: [Int], promptLength: Int) {
        self.tokenIDs = tokenIDs
        self.promptLength = promptLength
    }

    public var totalLength: Int { tokenIDs.count }
    public var answerLength: Int { tokenIDs.count - promptLength }
}

/// Renders one teacher example through the reasoning tokenizer's chat
/// template (im_start/im_end, generation prompt, EOS-terminated target) and
/// tokenizes once, storing token_ids + prompt_len — the book's pipeline.
/// Ch08 test 2 pins this against `sft_render_fixture.json`, which
/// transitively validates tokenizer variant, template, special tokens, and
/// EOS handling in one shot.
public struct ChatTemplateRenderer: Sendable {
    public let tokenizer: any ReasoningTokenizer

    public init(tokenizer: any ReasoningTokenizer) {
        self.tokenizer = tokenizer
    }

    public func render(question: String, thinking: String, content: String, includeThinkTags: Bool = true) throws -> SFTExample {
        throw ReasoningKitError.unimplemented(#function)
    }
}

/// Length statistics over a dataset (book: mean ≈ 2,946 tokens, max 42k on
/// the teacher traces). `answerOnly` uses total − promptLen (Exercise 8.1).
public struct LengthStats: Sendable, Equatable {
    public var mean: Double
    public var min: Int
    public var max: Int
    public var minIndex: Int
    public var maxIndex: Int

    public init(mean: Double, min: Int, max: Int, minIndex: Int, maxIndex: Int) {
        self.mean = mean
        self.min = min
        self.max = max
        self.minIndex = minIndex
        self.maxIndex = maxIndex
    }
}

/// The chapter 8 dataset pipeline steps that run in Swift (formatting,
/// tokenizing, filtering, splitting); SFT itself runs on the Mac with the
/// book's code (ch. 8 amendment).
public enum SFTDataset {
    public static func lengthStats(_ examples: [SFTExample], answerOnly: Bool = false) throws -> LengthStats {
        throw ReasoningKitError.unimplemented(#function)
    }

    /// Book filter: keep examples **up to** `maxTokens` total length —
    /// boundary length 2048 is kept (12,000 → 6,695 on the book's data).
    public static func filter(
        _ examples: [SFTExample],
        maxTokens: Int = 2048
    ) throws -> (kept: [SFTExample], removed: [SFTExample]) {
        throw ReasoningKitError.unimplemented(#function)
    }
}

/// The chapter 8 train/val split, loaded from `split_indices.json` — explicit
/// indices recorded from the book's `random.Random(123)` shuffle. DIVERGENCE
/// D-002: we load the recorded split; we do not re-implement Python's RNG.
public struct SplitIndices: Sendable, Codable, Equatable {
    /// Positions into the *ordered* example list, post-shuffle order.
    public var validation: [Int]
    public var train: [Int]

    public init(validation: [Int], train: [Int]) {
        self.validation = validation
        self.train = train
    }

    public static func load(from url: URL) throws -> SplitIndices {
        throw ReasoningKitError.unimplemented(#function)
    }

    /// Applies the recorded indices to an ordered list of example IDs;
    /// the book takes the first 25 shuffled examples as validation.
    public func apply<T: Sendable>(to orderedItems: [T]) throws -> (train: [T], validation: [T]) {
        throw ReasoningKitError.unimplemented(#function)
    }
}
