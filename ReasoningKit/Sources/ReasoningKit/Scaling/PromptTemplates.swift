import Foundation

/// Prompt-variant axis for the eval harness (Exercise 3.4). The book found
/// the base model *very* prompt-sensitive: no template ≈ +50% relative for
/// the base model, and "Problem:" vs "Question:" shifts results double-digits.
public enum PromptVariant: String, Sendable, Codable, CaseIterable, Equatable {
    /// The book's canonical §3.9 `render_prompt` (uses "Question:").
    case bookDefault
    /// The sidebar variant ("Prompt template choices", printed p. 86): the
    /// MATH-500-standard wording that swaps "Question:" for "Problem:".
    case problemLabel
    /// No template at all — the raw problem text.
    case bare
}

/// One source of truth per string that reaches a model (R6). Every constant
/// here is transcribed verbatim from the book; the chapter snapshot tests pin
/// them, so any edit is a deliberate act.
public enum PromptTemplates {
    /// Book §3.9, Listing 3.13 `render_prompt` (printed p. 85), verbatim.
    /// Note: the label is "Question:" — the plan's earlier draft assumed
    /// "Problem:", but that wording is the sidebar's *alternative* template,
    /// covered by `PromptVariant.problemLabel`.
    /// Ends at "Answer:" with no trailing newline or space.
    public static func mathBoxed(question: String) -> String {
        """
        You are a helpful math assistant.
        Answer the question and write the final result on a new line as:
        \\boxed{ANSWER}

        Question:
        \(question)

        Answer:
        """
    }

    /// Renders `question` under the given variant (Exercise 3.4).
    public static func math(question: String, variant: PromptVariant) -> String {
        switch variant {
        case .bookDefault:
            return mathBoxed(question: question)
        case .problemLabel:
            // The sidebar describes this as listing 3.13 with "Question:"
            // swapped for "Problem:"; only the label line changes.
            return """
            You are a helpful math assistant.
            Answer the question and write the final result on a new line as:
            \\boxed{ANSWER}

            Problem:
            \(question)

            Answer:
            """
        case .bare:
            return question
        }
    }

    /// Chapter 4's chain-of-thought instruction (printed p. 100): the book
    /// deliberately uses this phrasing over the classic "Let's think step by
    /// step." `cotInstruction` is the bare wording (what a UI shows and
    /// edits); `cotSuffix` is the append-ready form with the blank line the
    /// book puts before it.
    public static let cotInstruction = "Explain step by step."
    public static let cotSuffix = "\n\n" + cotInstruction

    public static func withCoT(_ renderedPrompt: String) -> String {
        renderedPrompt + cotSuffix
    }

    /// Book §5.7, Listing 5.10 `make_critique_prompt` (printed p. 169),
    /// verbatim. Receives the *raw* question and the *full* draft text (not
    /// the extracted answer). Label is "Draft answer:" here but "Previous
    /// answer:" in the refine prompt — the asymmetry is the book's.
    public static func critique(question: String, draft: String) -> String {
        """
        You are a meticulous reviewer. Identify logical errors, missing steps, or arithmetic mistakes. If the answer seems correct, say so briefly. Then propose a concise plan to fix issues.

        Question:
        \(question)

        Draft answer:
        \(draft)

        Write a short critique and bullet-point fix plan (under ~120 words).
        Critique:
        """
    }

    /// Book §5.7, Listing 5.11 `make_refine_prompt` (printed p. 170), verbatim.
    public static func refine(question: String, draft: String, critique: String) -> String {
        """
        Revise the answer using the critique. Keep it concise and end with a final boxed result: \\boxed{ANSWER}

        Question:
        \(question)

        Previous answer:
        \(draft)

        Critique:
        \(critique)

        Revised answer:
        """
    }
}
