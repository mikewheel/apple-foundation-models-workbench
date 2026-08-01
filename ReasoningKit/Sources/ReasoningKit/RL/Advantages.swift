import Foundation

/// GRPO group-relative advantages (book Listing 6.8, printed p. 201):
///
///     advantages = (rewards - rewards.mean()) / (rewards.std() + 1e-4)
///
/// `std` is the *sample* standard deviation (PyTorch default, Bessel's
/// correction / ddof=1) — the book's own reference output pins it:
/// rewards [1, 1, 0, 0] → advantages [±0.8659], which only ddof=1 produces.
/// Epsilon is added to the std, not inside a sqrt.
///
/// All-equal rewards ⇒ all-zero advantages ⇒ zero gradient. That behavior is
/// intentional (Exercise 6.2, appendix B): if all rollouts are equally good
/// or equally bad there is no relative signal to reinforce or suppress —
/// answers all correct need no update, and answers all wrong must not have
/// their behavior reinforced.
public enum Advantages {
    public static let epsilon = 1e-4

    public static func groupStandardized(
        _ rewards: [Double],
        epsilon: Double = Advantages.epsilon
    ) throws -> [Double] {
        throw ReasoningKitError.unimplemented(#function)
    }
}
