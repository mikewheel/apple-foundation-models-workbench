import Foundation

/// Chapter 8's answer-only cross-entropy: shift by one, compute CE only from
/// position `max(promptLen-1, 0)` onward — loss on the teacher's tokens, not
/// the prompt. This is chapter 5's logprob machinery wearing a loss sign:
/// CE(answer) == -mean(answerTokenLogprobs) (Ch08 test 7 pins the identity),
/// which is why the phone can compute real validation loss with no training
/// capability at all (ch. 8 amendment).
public enum CrossEntropy {
    /// Index of the first scored logit row: max(promptLength - 1, 0).
    /// Stubbed with a sentinel (Int.min) so tests fail red rather than
    /// accidentally passing on a hand-rolled duplicate of the formula.
    public static func firstScoredLogitIndex(promptLength: Int) -> Int {
        Int.min // TODO: max(promptLength - 1, 0) — implement in chapter 8
    }

    /// Mean answer-only CE over one example. `allPositionLogits[i]` are the
    /// next-token logits after consuming `tokens[0...i]`, exactly as in
    /// `TeacherForcedScoring`.
    public static func answerOnlyCE(
        allPositionLogits: [[Double]],
        tokens: [Int],
        promptLength: Int
    ) throws -> Double {
        throw ReasoningKitError.unimplemented(#function)
    }

    /// On-device validation loss for a model over recorded validation
    /// examples: mean answer-token CE via teacher forcing (Ch08 test 8
    /// compares against the Mac golden within quantized tolerance).
    public static func validationLoss(
        model: any TokenLevelModel,
        examples: [SFTExample]
    ) async throws -> Double {
        throw ReasoningKitError.unimplemented(#function)
    }
}
