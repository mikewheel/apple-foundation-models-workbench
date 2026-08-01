import Foundation

/// Chapter 8 hard-distillation data formatting: each teacher example becomes
/// `<think>{thinking}</think>\n\n{content}` before chat-template rendering.
public enum TraceFormatting {
    /// Exact book shape. Empty or missing content is a thrown
    /// `ReasoningKitError.invalidInput`, never a silently empty string
    /// (Ch08 test 1). `includeThinkTags: false` is Exercise 8.2's variant
    /// (distill without think tags and compare).
    public static func render(
        thinking: String,
        content: String,
        includeThinkTags: Bool = true
    ) throws -> String {
        throw ReasoningKitError.unimplemented(#function)
    }
}
