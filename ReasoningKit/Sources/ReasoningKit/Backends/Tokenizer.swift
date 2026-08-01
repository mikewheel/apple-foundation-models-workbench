import Foundation

/// Wrapper over the tokenizer that ships inside the exported Core AI bundle
/// (HF `tokenizer.json`). Verified against fixtures recorded from the book's
/// `Qwen3Tokenizer` — never trusted silently (ch. 2 amendment).
public protocol ReasoningTokenizer: Sendable {
    var vocabSize: Int { get }
    var eosTokenID: Int { get }
    func encode(_ text: String) throws -> [Int]
    func decode(_ ids: [Int]) throws -> String
}

/// Known constants of the book's model family, used by metadata assertions.
public enum QwenConstants {
    /// Qwen3-0.6B output head / vocab size (book appendix C).
    public static let vocabSize = 151_936
    /// Context length fixed at iOS export time (plan ch. 1 first moves).
    public static let iOSContextLength = 4096
}

/// `<think>` tag token IDs. The base Qwen3 tokenizer lacks the tags as single
/// tokens but has reserved slots at these IDs; the reasoning-variant tokenizer
/// has them natively (book §7.x). Per the ch. 7 amendment, any tag-augmentation
/// of the base tokenizer happens at *export time* (tokenizer resource), never
/// by mutating tokenizer state in Swift.
public enum SpecialTokens {
    public static let thinkOpen = 151_667
    public static let thinkClose = 151_668
}

/// The real tokenizer, loaded from a bundle's `tokenizer.json`.
///
/// TODO(R2): implement over the exported bundle's tokenizer resource. The
/// `apple/coreai-models` Swift package pulls `huggingface/swift-transformers`,
/// whose `Tokenizers` module is the expected loading path — read that package
/// source for the exact API before implementing; do not invent symbols.
public struct QwenTokenizer: ReasoningTokenizer {
    public enum Variant: String, Sendable, Codable {
        case base
        case reasoning
    }

    public let variant: Variant

    public init(tokenizerJSON: URL, variant: Variant = .base) throws {
        self.variant = variant
        throw ReasoningKitError.unimplemented(#function)
    }

    public var vocabSize: Int { QwenConstants.vocabSize }
    public var eosTokenID: Int { -1 } // real value comes from tokenizer config

    public func encode(_ text: String) throws -> [Int] {
        throw ReasoningKitError.unimplemented(#function)
    }

    public func decode(_ ids: [Int]) throws -> String {
        throw ReasoningKitError.unimplemented(#function)
    }
}

/// Placeholder tokenizer held by backends that failed to load. Every call
/// throws; nothing downstream can silently "work" against it.
public struct UnimplementedTokenizer: ReasoningTokenizer {
    public init() {}
    public var vocabSize: Int { 0 }
    public var eosTokenID: Int { -1 }
    public func encode(_ text: String) throws -> [Int] {
        throw ReasoningKitError.unimplemented("UnimplementedTokenizer.encode")
    }
    public func decode(_ ids: [Int]) throws -> String {
        throw ReasoningKitError.unimplemented("UnimplementedTokenizer.decode")
    }
}
