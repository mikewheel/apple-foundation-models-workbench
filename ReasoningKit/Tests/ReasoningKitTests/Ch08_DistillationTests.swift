import Foundation
import Testing
@testable import ReasoningKit

/// Chapter 8 — Distilling reasoning models for efficient reasoning
/// (book pp. 267–304; plan §Chapter 8, tests 1–10 + Exercise 8.2).
///
/// Hard distillation = SFT on teacher text. The Swift side owns the dataset
/// pipeline (formatting, tokenizing, filtering, splitting) and the on-device
/// answer-only cross-entropy (= ch. 5's logprob machinery wearing a loss
/// sign); SFT itself runs on the Mac with the book's code.
@Suite("Chapter 8 — Distillation")
struct Ch08_DistillationTests {

    // MARK: - Helpers

    /// A vocab-wide ln-probability row putting probability `p` on `target`
    /// and spreading the remaining mass uniformly over the other tokens.
    /// Because the row is a *valid* ln-probability distribution
    /// (sum of exp == 1), softmax(row) reproduces exactly the same
    /// probabilities — so the target's logprob is exactly ln(p) whether the
    /// implementation reads raw ln-prob rows or re-normalizes.
    private static func lnProbRow(vocab: Int, target: Int, p: Double) -> [Double] {
        let rest = (1.0 - p) / Double(vocab - 1)
        var row = [Double](repeating: Foundation.log(rest), count: vocab)
        row[target] = Foundation.log(p)
        return row
    }

    /// A uniform ln-probability row: a "poison" filler for positions that
    /// must never be scored — its value at every index differs from every
    /// target ln(p) used in the scored rows, so any off-by-one shift changes
    /// the computed CE detectably.
    private static func uniformRow(vocab: Int) -> [Double] {
        [Double](repeating: Foundation.log(1.0 / Double(vocab)), count: vocab)
    }

    /// Golden schema for `val_loss_golden.json` (Ch08 test 8): the recorded
    /// validation examples plus the Mac-computed mean answer-token CE.
    struct Ch08ValLossGolden: Codable {
        var examples: [SFTExample]
        var meanCE: Double
    }

    // MARK: - 1. Trace formatting

    /// Ch08 test 1 (book ch. 8: format each example as
    /// `<think>{thinking}</think>\n\n{content}`): exact shape; empty/missing
    /// content is a thrown `ReasoningKitError.invalidInput`, never a silently
    /// empty string.
    @Test(.tags(.unit))
    func traceFormattingJoinsThinkAndContent() throws {
        let rendered = try TraceFormatting.render(
            thinking: "step1\nstep2",
            content: "\\boxed{4}")
        #expect(rendered == "<think>step1\nstep2</think>\n\n\\boxed{4}")

        // Empty content → invalidInput. Pattern-match the case only (the
        // message is unconstrained). Today's stub throws .unimplemented, so
        // the match fails — correctly red.
        do {
            let empty = try TraceFormatting.render(thinking: "step1\nstep2", content: "")
            Issue.record("Empty content must throw ReasoningKitError.invalidInput; got \(empty.isEmpty ? "an empty string" : "'\(empty)'") instead")
        } catch let error as ReasoningKitError {
            if case .invalidInput = error {
                // Correct error contract.
            } else {
                Issue.record("Expected ReasoningKitError.invalidInput for empty content, got \(error)")
            }
        } catch {
            Issue.record("Expected ReasoningKitError.invalidInput for empty content, got \(error)")
        }
    }

    // MARK: - 2. Chat-template render parity

    /// Ch08 test 2 (book ch. 8: render through the reasoning tokenizer's chat
    /// template — im_start/im_end, generation prompt, EOS-terminated target;
    /// tokenize once, store token_ids + prompt_len). Pins the one fully
    /// rendered example in `sft_render_fixture.json`: Swift token IDs and
    /// prompt_len equal the fixture exactly. This single test transitively
    /// validates tokenizer variant, template, special tokens, and EOS
    /// handling.
    @Test(
        .tags(.parity),
        .enabled(if: TestEnvironment.nonUnitEnabled, "Skipped under the UnitOnly plan."),
        .enabled(if: Fixtures.exists("sft_render_fixture.json"), Fixtures.skipMessage("sft_render_fixture.json")),
        .enabled(if: Fixtures.exists("tokenizer_reasoning.json"), Fixtures.skipMessage("tokenizer_reasoning.json")))
    func chatTemplateRenderMatchesPythonFixture() throws {
        let fixture = try Fixtures.load(SFTRenderFixture.self, from: "sft_render_fixture.json")
        let tokenizerURL = try #require(Fixtures.url("tokenizer_reasoning.json"))
        let tokenizer = try QwenTokenizer(tokenizerJSON: tokenizerURL, variant: .reasoning)
        let renderer = ChatTemplateRenderer(tokenizer: tokenizer)

        let example = try renderer.render(
            question: fixture.question,
            thinking: fixture.thinking,
            content: fixture.content)

        #expect(example.tokenIDs == fixture.tokenIDs, "rendered token IDs must equal the Python fixture exactly")
        #expect(example.promptLength == fixture.promptLen, "prompt_len must equal the Python fixture exactly")
    }

    // MARK: - 3. Length statistics

    /// Ch08 test 3 / Exercise 8.1 (book: teacher traces mean ≈2,946 tokens,
    /// max 42k): mean/min/max with indices over synthetic examples, and the
    /// `answerOnly` variant (total − promptLen).
    @Test(.tags(.unit))
    func lengthStatsComputed() throws {
        let examples = [10, 20, 30].map {
            SFTExample(tokenIDs: Array(repeating: 1, count: $0), promptLength: 2)
        }

        let total = try SFTDataset.lengthStats(examples)
        #expect(abs(total.mean - 20.0) < 1e-9, "total mean")
        #expect(total.min == 10, "total min")
        #expect(total.minIndex == 0, "total min index")
        #expect(total.max == 30, "total max")
        #expect(total.maxIndex == 2, "total max index")

        let answer = try SFTDataset.lengthStats(examples, answerOnly: true)
        #expect(abs(answer.mean - 18.0) < 1e-9, "answer-only mean (total − promptLen)")
        #expect(answer.min == 8, "answer-only min")
        #expect(answer.minIndex == 0, "answer-only min index")
        #expect(answer.max == 28, "answer-only max")
        #expect(answer.maxIndex == 2, "answer-only max index")
    }

    // MARK: - 4. Length filter

    /// Ch08 test 4 (book: **filter to ≤2048 tokens**, 12,000 → 6,695;
    /// boundary length 2048 is KEPT — the book says "up to 2048").
    @Test(.tags(.unit))
    func filterAtMax2048() throws {
        let examples = [2047, 2048, 2049].map {
            SFTExample(tokenIDs: Array(repeating: 1, count: $0), promptLength: 2)
        }

        let (kept, removed) = try SFTDataset.filter(examples)

        #expect(kept.count == 2, "2047 and the 2048 boundary are kept")
        #expect(kept.map(\.totalLength) == [2047, 2048], "kept lengths")
        #expect(removed.count == 1, "only 2049 is removed")
        #expect(removed.map(\.totalLength) == [2049], "removed lengths")
    }

    // MARK: - 5. Recorded split

    /// Ch08 test 5 (book: shuffle with seed 123, first 25 → validation;
    /// DIVERGENCE D-002: we load the recorded `split_indices.json` rather
    /// than re-implementing Python's RNG). Red until the fixture and the
    /// loader land — `Fixtures.load`-style resourceMissing is the intended
    /// failure while unrecorded.
    @Test(.tags(.unit))
    func splitLoadsRecordedIndices() throws {
        let url = Fixtures.url("split_indices.json")
            ?? URL(fileURLWithPath: "/unrecorded/split_indices.json")
        let split = try SplitIndices.load(from: url)

        let ids = (0..<12_000).map { String(format: "ex%05d", $0) }

        let first = try split.apply(to: ids)
        #expect(first.validation.count == 25, "book: first 25 shuffled examples are validation")
        #expect(first.train.count == 11_975, "12,000 − 25 train examples")

        let second = try split.apply(to: ids)
        #expect(second.validation == first.validation, "validation membership deterministic across apply calls")
        #expect(second.train == first.train, "train membership deterministic across apply calls")
    }

    // MARK: - 6. Answer-only mask

    /// Ch08 test 6 (book: shift by one, compute CE only from position
    /// `max(promptLen−1, 0)` onward — loss on the teacher's tokens, not the
    /// prompt). `firstScoredLogitIndex` is currently an Int.min sentinel, so
    /// the table fails red rather than passing on a hand-rolled duplicate of
    /// the formula. The 6-token toy then pins the token/target off-by-one.
    @Test(.tags(.unit))
    func answerOnlyMaskIndices() throws {
        let cases: [(promptLength: Int, expected: Int, label: String)] = [
            (0, 0, "promptLen 0 → 0"),
            (1, 0, "promptLen 1 → 0"),
            (5, 4, "promptLen 5 → 4"),
        ]
        for c in cases {
            #expect(
                CrossEntropy.firstScoredLogitIndex(promptLength: c.promptLength) == c.expected,
                "first scored logit index = max(promptLen−1, 0): \(c.label)")
        }

        // 6-token toy: vocab 5, tokens [0,1,2,3,4,1], promptLength 2.
        // Scored logit rows are 1–4, predicting tokens 2, 3, 4, 1 with chosen
        // probabilities p = 0.5, 0.25, 0.125, 0.0625. Rows 0 and 5 are
        // uniform poison rows: they are never scored, and any off-by-one
        // shift drags a uniform ln(0.2) (or a wrong in-row index) into the
        // mean, moving the CE detectably.
        let vocab = 5
        let tokens = [0, 1, 2, 3, 4, 1]
        let rows: [[Double]] = [
            Self.uniformRow(vocab: vocab),                       // row 0: poison
            Self.lnProbRow(vocab: vocab, target: 2, p: 0.5),     // row 1 → tokens[2]
            Self.lnProbRow(vocab: vocab, target: 3, p: 0.25),    // row 2 → tokens[3]
            Self.lnProbRow(vocab: vocab, target: 4, p: 0.125),   // row 3 → tokens[4]
            Self.lnProbRow(vocab: vocab, target: 1, p: 0.0625),  // row 4 → tokens[5]
            Self.uniformRow(vocab: vocab),                       // row 5: poison
        ]

        let ce = try CrossEntropy.answerOnlyCE(
            allPositionLogits: rows,
            tokens: tokens,
            promptLength: 2)

        // Hand-computed: −mean(ln 0.5, ln 0.25, ln 0.125, ln 0.0625)
        //              = ln 2 · (1+2+3+4)/4 = 2.5·ln 2 ≈ 1.7328679513998633.
        let expected = -(Foundation.log(0.5) + Foundation.log(0.25) + Foundation.log(0.125) + Foundation.log(0.0625)) / 4.0
        #expect(abs(ce - expected) < 1e-9, "answer-only CE over the 4 answer tokens (2.5·ln 2)")
    }

    // MARK: - 7. CE == −mean logprob identity

    /// Ch08 test 7 (ch. 8 amendment: on-device val loss is real —
    /// CE = −mean answer-token logprob, i.e. ch. 5's machinery). Same rows as
    /// ch. 5 test 3's construction: tokens [0,1,2,3,4], promptLength 2,
    /// row1[2] = ln 0.5, row2[3] = ln 0.25, row3[4] = ln 0.125.
    @Test(.tags(.unit))
    func ceEqualsNegativeMeanLogprobOnToy() throws {
        let vocab = 5
        let tokens = [0, 1, 2, 3, 4]
        let rows: [[Double]] = [
            Self.uniformRow(vocab: vocab),                      // row 0: never scored
            Self.lnProbRow(vocab: vocab, target: 2, p: 0.5),    // row 1 → tokens[2]
            Self.lnProbRow(vocab: vocab, target: 3, p: 0.25),   // row 2 → tokens[3]
            Self.lnProbRow(vocab: vocab, target: 4, p: 0.125),  // row 3 → tokens[4]
            Self.uniformRow(vocab: vocab),                      // row 4: never scored
        ]

        let ce = try CrossEntropy.answerOnlyCE(
            allPositionLogits: rows,
            tokens: tokens,
            promptLength: 2)
        let logprobs = try TeacherForcedScoring.answerTokenLogprobs(
            allPositionLogits: rows,
            tokens: tokens,
            promptLength: 2)
        let meanLogprob = try TeacherForcedScoring.meanLogprob(logprobs)

        #expect(abs(ce - (-meanLogprob)) < 1e-9, "CE(answer) == −mean(answerLogprobs)")
        #expect(abs(ce - 1.3862943611198906) < 1e-9, "−mean(ln 0.5, ln 0.25, ln 0.125) = ln 4")
    }

    // MARK: - 8. On-device validation loss vs. Mac golden

    /// Ch08 test 8 (ch. 8 amendment: the phone can score any checkpoint on
    /// the validation set with no training capability at all — a `.parity`
    /// anchor for the whole export pipeline): base-model mean CE over the
    /// recorded validation examples vs. the Mac golden within 2e-2
    /// (quantized tolerance; tighten empirically).
    @Test(
        .tags(.device, .parity),
        .enabled(if: TestEnvironment.coreAIArtifactAvailable(.coreAI_qwen3_0_6b_base), TestEnvironment.coreAISkipMessage(.coreAI_qwen3_0_6b_base)),
        .enabled(if: Fixtures.exists("val_loss_golden.json"), Fixtures.skipMessage("val_loss_golden.json")))
    func deviceValLossNearMacGolden() async throws {
        let golden = try Fixtures.load(Ch08ValLossGolden.self, from: "val_loss_golden.json")
        let bundleURL = try ModelStore.url(for: .coreAI_qwen3_0_6b_base)
        let model = try CoreAIBackend(bundleURL: bundleURL, id: .coreAI_qwen3_0_6b_base)

        let loss = try await CrossEntropy.validationLoss(model: model, examples: golden.examples)

        #expect(abs(loss - golden.meanCE) < 2e-2, "on-device mean CE vs. Mac golden (quantized tolerance 2e-2)")
    }

    // MARK: - 9. Distilled vs. base A/B report (milestone)

    /// Ch08 test 9 (ch. 8 amendment: the end-state demo — base vs. distilled
    /// on the same dev25 harness): the ch. 6 A/B harness pointed at
    /// (base, distilled). Report exists, both accuracy figures and mean
    /// lengths present. Red until the Mac SFT run + export lands (M5) —
    /// milestone tests gate ONLY on runHeavy so they FAIL on missing
    /// artifacts when run explicitly, never skip forever.
    @Test(
        .tags(.device, .heavy, .milestone),
        .enabled(if: TestEnvironment.runHeavy, Comment(rawValue: TestEnvironment.heavySkipMessage)))
    func distilledVsBaseComparisonReport() async throws {
        let baseURL = try ModelStore.url(for: .coreAI_qwen3_0_6b_base)
        let distilledURL = try ModelStore.url(for: .coreAI_qwen3_0_6b_distilled)
        let base = try CoreAIBackend(bundleURL: baseURL, id: .coreAI_qwen3_0_6b_base)
        let distilled = try CoreAIBackend(bundleURL: distilledURL, id: .coreAI_qwen3_0_6b_distilled)

        let problems = try MathDataset.dev25()
        let report = try await ABEvalHarness.compare(
            base: base,
            candidate: distilled,
            problems: problems,
            dataset: "dev25")

        #expect(report.baseline.backend == .coreAI_qwen3_0_6b_base, "baseline column is the base artifact")
        #expect(report.candidate.backend == .coreAI_qwen3_0_6b_distilled, "candidate column is the distilled artifact")
        #expect(report.baseline.accuracy >= 0.0 && report.baseline.accuracy <= 1.0, "base accuracy figure present")
        #expect(report.candidate.accuracy >= 0.0 && report.candidate.accuracy <= 1.0, "distilled accuracy figure present")
        #expect(report.baseline.avgResponseLength > 0.0, "base mean response length present")
        #expect(report.candidate.avgResponseLength > 0.0, "distilled mean response length present")
    }

    // MARK: - 10. Definition of done (milestone)

    /// Ch08 test 10 (book headline: distillation beats the small model's own
    /// RLVR): distilled accuracy strictly greater than the recorded base
    /// baseline on dev25. This is the project's definition of done; it stays
    /// red until it isn't.
    @Test(
        .tags(.device, .heavy, .milestone),
        .enabled(if: TestEnvironment.runHeavy, Comment(rawValue: TestEnvironment.heavySkipMessage)))
    func distilledImprovesOnDev25() async throws {
        let base = try #require(
            try Baselines.latest(backend: .coreAI_qwen3_0_6b_base, dataset: "dev25"),
            "a recorded base baseline on dev25 must exist first (Ch03 test 13 machinery)")

        let distilledURL = try ModelStore.url(for: .coreAI_qwen3_0_6b_distilled)
        let distilled = try CoreAIBackend(bundleURL: distilledURL, id: .coreAI_qwen3_0_6b_distilled)
        let problems = try MathDataset.dev25()

        let report = try await EvalHarness().run(
            backend: distilled,
            problems: problems,
            dataset: "dev25")

        #expect(report.accuracy > base.accuracy, "distilled must STRICTLY beat the recorded base baseline on dev25")
    }

    // MARK: - Exercise 8.2

    /// Exercise 8.2 (book: distill without think tags and compare): the
    /// `includeThinkTags: false` variant contains neither tag and still
    /// carries the content verbatim.
    ///
    /// TODO: transcribe the appendix-B 8.2 solution's exact stripped shape
    /// into this doc comment before implementing — the precise joined form
    /// (thinking retained? separator?) is implementation-defined until then;
    /// this test pins only the tag-free + content-verbatim contract.
    @Test(.tags(.unit))
    func strippedVariantOmitsTags() throws {
        let rendered = try TraceFormatting.render(
            thinking: "step1\nstep2",
            content: "\\boxed{4}",
            includeThinkTags: false)

        #expect(!rendered.contains("<think>"), "stripped variant must omit the opening tag")
        #expect(!rendered.contains("</think>"), "stripped variant must omit the closing tag")
        #expect(rendered.contains("\\boxed{4}"), "content must survive verbatim")
    }
}
