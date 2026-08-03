import Foundation
import Testing
@testable import ReasoningKit

/// Chapter 3 — Evaluating reasoning models (book pp. 57–93; plan lines 203–233).
///
/// The pure-Swift TDD heartland: answer extraction (§3.4, Listings 3.4/3.5),
/// normalization (§3.5, Listing 3.6), the two-stage grader (§3.7,
/// Listing 3.10) with the parser garbage guard (Listing 3.7), the strict
/// boxed-answer prompt template (§3.9, Listing 3.13), MATH-500 loading, and
/// the end-to-end eval harness. Plus Exercises 3.2–3.4.
@Suite("Chapter 3 — Verifier + MATH-500 evaluation")
struct Ch03_VerifierTests {

    // MARK: - Extraction (§3.4, Listings 3.4/3.5; plan items 1–3)

    /// Plan item 1 — book Listing 3.4 `get_last_boxed` + Listing 3.5:
    /// the LAST `\boxed{…}` wins (`rfind`), braces are depth-counted, and the
    /// content is `.strip().strip("$ ")` — whitespace and `$` stripped but
    /// punctuation KEPT (`\boxed{ 14/3. }` → `"14/3."`).
    @Test(.tags(.unit))
    func extractsLastBoxed() throws {
        let cases: [(label: String, input: String, expected: String)] = [
            ("last box wins", "so \\boxed{1} no wait \\boxed{2}", "2"),
            ("$ and whitespace stripped", "\\boxed{ $ 14 $ }", "14"),
            ("punctuation kept", "answer: \\boxed{ 14/3. }", "14/3."),
            ("nested braces depth-counted", "\\boxed{\\dfrac{14}{3}}", "\\dfrac{14}{3}"),
        ]
        for c in cases {
            let got = try AnswerExtraction.extractFinalCandidate(c.input)
            #expect(got == c.expected, "\(c.label): extractFinalCandidate(\(c.input))")
        }
    }

    /// Plan item 2 — no box → the LAST match of the book's number regex
    /// `-?(?:\d+/\d+|\d+(?:\.\d+)?(?:[eE][+-]?\d+)?)` over the ORIGINAL text:
    /// fractions, decimals, scientific notation, negatives.
    @Test(.tags(.unit))
    func extractFallbackLastNumber() throws {
        let cases: [(label: String, input: String, expected: String)] = [
            ("fraction (book example)", "abc < > 14/3 abc", "14/3"),
            ("decimal", "the value is 2.25 exactly", "2.25"),
            ("scientific notation", "roughly 2.5e10 particles", "2.5e10"),
            ("negative, last match wins", "went from 5 down to -3", "-3"),
        ]
        for c in cases {
            let got = try AnswerExtraction.extractFinalCandidate(c.input)
            #expect(got == c.expected, "\(c.label): extractFinalCandidate(\(c.input))")
        }
    }

    /// Plan item 3 — the Listing 3.5 fallback modes: `numberOnly` with no
    /// number → `""`; `none` with no box → `""` (even when a number exists);
    /// the default `numberThenFull` with neither box nor number → whole text;
    /// empty input → `""`.
    @Test(.tags(.unit))
    func extractFallbackModes() throws {
        let noNumber = try AnswerExtraction.extractFinalCandidate(
            "no digits here", fallback: .numberOnly)
        #expect(noNumber == "", ".numberOnly with no number returns empty string")

        let noBox = try AnswerExtraction.extractFinalCandidate(
            "the answer is 42", fallback: ExtractionFallback.none)
        #expect(noBox == "", ".none with no box returns empty string, ignoring the number")

        let wholeText = try AnswerExtraction.extractFinalCandidate("no digits here")
        #expect(wholeText == "no digits here",
                "default .numberThenFull with neither box nor number returns the whole text")

        let empty = try AnswerExtraction.extractFinalCandidate("")
        #expect(empty == "", "empty input returns empty string")
    }

    // MARK: - Normalization (§3.5, Listing 3.6; plan items 4–5)

    /// Plan item 4 — every fraction spelling collapses to the canonical
    /// `(14)/(3)`: `\dfrac`/`\tfrac` → `\frac` (LATEX_FIXES), `$` removal,
    /// `\text{…}` unwrap + display-math wrapper strip, then
    /// `\frac{a}{b}` → `(a)/(b)`.
    @Test(.tags(.unit))
    func normalizeFractionForms() throws {
        let cases: [(label: String, input: String)] = [
            ("dfrac", "\\dfrac{14}{3}"),
            ("frac", "\\frac{14}{3}"),
            ("dollar-wrapped plain fraction", "$14/3$"),
            ("text-wrapped display math", "\\text{\\[\\frac{14}{3}\\]}"),
        ]
        for c in cases {
            let got = try Normalization.normalizeText(c.input)
            #expect(got == "(14)/(3)", "\(c.label): normalizeText(\(c.input))")
        }
    }

    /// Plan item 5 — table-driven over the documented §3.5 rule list
    /// (Listing 3.6; the ordered rules are transcribed in
    /// `Verifier/Normalization.swift`'s doc comment).
    @Test(.tags(.unit))
    func normalizeSqrtSuperscriptsDegreesThousands() throws {
        let cases: [(label: String, input: String, expected: String)] = [
            ("unicode superscript attached to base", "x²", "x**2"),
            ("degree sign", "45°", "45"),
            ("caret circ", "45^\\circ", "45"),
            ("caret braced circ", "45^{\\circ}", "45"),
            ("thousands separator", "1,234", "1234"),
            ("sqrt braced", "\\sqrt{2}", "sqrt(2)"),
            ("sqrt spaced", "\\sqrt 2", "sqrt(2)"),
            ("percent", "50\\%", "50"),
            ("cdot between digits", "2\\cdot3", "2*3"),
            ("multiple-choice label", "A. 5", "5"),
            ("chat special token", "<|assistant|> 5", "5"),
            ("mixed number", "1 2/3", "1+2/3"),
            ("left/right", "\\left(3\\right)", "(3)"),
            ("caret power", "3^2", "3**2"),
        ]
        for c in cases {
            let got = try Normalization.normalizeText(c.input)
            #expect(got == c.expected, "\(c.label): normalizeText(\(c.input))")
        }
    }

    // MARK: - Grading (§3.7, Listing 3.10; plan items 6–8)

    /// Plan item 6 — `grade_answer` accepts equivalent forms: normalized
    /// string equality first, else per-part `MathExpr` equivalence
    /// (exact-rational: 28/6 == 14/3, finite decimals rationalize exactly,
    /// tuples compare element-wise, radicals reduce: 1/√2 == √2/2).
    ///
    /// NOTE two of the plan's original expectations were corrected against
    /// the book's *actual* code (we ran `grade_answer` itself to find out —
    /// see docs/divergences.md "plan corrections"): `("14/3.", "14/3")` and the
    /// cross-form pi tuple `("( 3, \frac{\pi}{2} )", "(3,pi/2)")` are both
    /// REJECTED by the book (sympy parses neither `14/3.` nor `\pi`), so they
    /// live in the reject test below. The same-form pi tuple passes via
    /// normalized string equality and is pinned here instead.
    @Test(.tags(.unit))
    func gradeAcceptsEquivalentForms() throws {
        let cases: [(label: String, model: String, truth: String)] = [
            ("unreduced fraction", "28/6", "14/3"),
            ("decimal vs fraction", "0.5", "1/2"),
            ("same-form pi tuple (string path)", "( 3, \\frac{\\pi}{2} )", "\\left( 3, \\frac{\\pi}{2} \\right)"),
            ("radical division", "\\frac{1}{\\sqrt{2}}", "\\frac{\\sqrt{2}}{2}"),
        ]
        for c in cases {
            let verdict = try Grader.gradeAnswer(modelAnswer: c.model, groundTruth: c.truth)
            #expect(verdict, "\(c.label): gradeAnswer(\(c.model), \(c.truth)) must accept")
        }
    }

    /// Plan item 7 — non-equivalent (or book-unparseable) values are
    /// rejected. The last two rows are the plan corrections noted above: the
    /// book's grader really does reject them, verified by running it.
    @Test(.tags(.unit))
    func gradeRejectsNonEquivalent() throws {
        let cases: [(label: String, model: String, truth: String)] = [
            ("integer vs fraction", "10", "14/3"),
            ("different fractions", "1/3", "2/3"),
            ("trailing-dot decimal is unparseable (book behavior)", "14/3.", "14/3"),
            ("cross-form pi: \\pi never parses (book behavior)", "( 3, \\frac{\\pi}{2} )", "(3,pi/2)"),
        ]
        for c in cases {
            let verdict = try Grader.gradeAnswer(modelAnswer: c.model, groundTruth: c.truth)
            #expect(!verdict, "\(c.label): gradeAnswer(\(c.model), \(c.truth)) must reject")
        }
    }

    /// Plan item 8 — the grader is total and bounded on garbage, mirroring
    /// the parser's >2000-char guard (Listing 3.7: `len(expr) > 2000 → None`):
    /// a 5,000-char input yields a Bool verdict in < 50 ms, no crash, and the
    /// string-compare path still answers (identical garbage grades true).
    @Test(.tags(.unit))
    func graderBoundedOnGarbage() throws {
        let garbage = String(repeating: "x+", count: 2_500)
        try #require(garbage.count == 5_000)
        let clock = ContinuousClock()

        var mismatchVerdict = true
        let mismatchTime = try clock.measure {
            mismatchVerdict = try Grader.gradeAnswer(modelAnswer: garbage, groundTruth: "14/3")
        }
        #expect(!mismatchVerdict, "5,000-char garbage vs 14/3: parse-guarded path must reject")
        #expect(mismatchTime < .milliseconds(50), "garbage verdict must return in < 50 ms")

        var identityVerdict = false
        let identityTime = try clock.measure {
            identityVerdict = try Grader.gradeAnswer(modelAnswer: garbage, groundTruth: garbage)
        }
        #expect(identityVerdict, "identical garbage: the string-compare path still answers true")
        #expect(identityTime < .milliseconds(50), "identity verdict must return in < 50 ms")
    }

    /// Plan item 9 — 100% agreement with the book grader's recorded verdicts
    /// (`verifier_corpus.json`, recorded by tools/record_fixtures.py on the
    /// Mac). A disagreement means: extend `MathExpr`, or (rarely, with
    /// justification) move the case to a documented exclusion list in
    /// docs/divergences.md. Target: zero exclusions.
    @Test(
        .tags(.parity),
        .enabled(if: TestEnvironment.nonUnitEnabled, "Skipped under the UnitOnly plan."),
        .enabled(if: Fixtures.exists("verifier_corpus.json"), Fixtures.skipMessage("verifier_corpus.json")))
    func graderMatchesPythonCorpus() throws {
        let corpus = try Fixtures.load([VerifierCorpusEntry].self, from: "verifier_corpus.json")
        try #require(!corpus.isEmpty, "verifier_corpus.json must contain at least one entry")
        for entry in corpus {
            // extract_first rows are full model responses: grade the
            // extracted candidate, exactly as the harness does.
            let candidate = entry.extractFirst
                ? try AnswerExtraction.extractFinalCandidate(entry.modelAnswer)
                : entry.modelAnswer
            let verdict = try Grader.gradeAnswer(
                modelAnswer: candidate, groundTruth: entry.groundTruth)
            #expect(
                verdict == entry.verdict,
                "corpus disagreement: (model_answer: \(entry.modelAnswer.prefix(80)), ground_truth: \(entry.groundTruth), book verdict: \(entry.verdict), Swift verdict: \(verdict))")
        }
    }

    // MARK: - Datasets (plan item 10)

    /// Plan item 10a — the bundled MATH-500 test set: exactly 500 problems,
    /// schema-complete (`problem/answer/solution/level/subject/unique_id`),
    /// level ∈ 1...5. Red until the dataset resource is bundled
    /// (tools/record_fixtures.py).
    @Test(.tags(.unit))
    func math500BundleLoads() throws {
        let problems = try MathDataset.math500()
        #expect(problems.count == 500, "MATH-500 has exactly 500 problems")
        #expect(
            problems.allSatisfy {
                !$0.problem.isEmpty && !$0.answer.isEmpty && !$0.solution.isEmpty
                    && !$0.subject.isEmpty && !$0.uniqueID.isEmpty
            },
            "every problem is schema-complete: all string fields non-empty")
        #expect(
            problems.allSatisfy { (1...5).contains($0.level) },
            "every problem's level is in 1...5")
    }

    /// Plan item 10b — the 25-problem dev subset is stratified: exactly 5
    /// problems per level 1–5.
    @Test(.tags(.unit))
    func dev25StratifiedAcrossLevels() throws {
        let problems = try MathDataset.dev25()
        #expect(problems.count == 25, "dev25 has exactly 25 problems")
        let byLevel = Dictionary(grouping: problems, by: \.level)
        for level in 1...5 {
            #expect(byLevel[level]?.count == 5, "level \(level): exactly 5 problems")
        }
    }

    // MARK: - Prompt template (§3.9, Listing 3.13; plan item 11)

    /// Plan item 11 — `PromptTemplates.mathBoxed(question:)` matches the
    /// checked-in snapshot transcribed verbatim from book §3.9's
    /// `render_prompt` (Listing 3.13, printed p. 85; R6). Note the label is
    /// "Question:" — the sidebar's "Problem:" wording is
    /// `PromptVariant.problemLabel`. No trailing newline after "Answer:".
    /// Any edit to this template is a deliberate act.
    @Test(.tags(.unit))
    func promptTemplateSnapshotIsStable() {
        let expected = """
        You are a helpful math assistant.
        Answer the question and write the final result on a new line as:
        \\boxed{ANSWER}

        Question:
        What is 1+1?

        Answer:
        """
        #expect(
            PromptTemplates.mathBoxed(question: "What is 1+1?") == expected,
            "§3.9 render_prompt snapshot (R6): any change to this string is a deliberate act")
    }

    // MARK: - Eval harness + baselines (plan items 12–13)

    /// Plan item 12 — greedy run of BOTH backends over dev25 via
    /// `EvalHarness`; per backend: the report is persisted (EvalReportStore),
    /// has 25 rows, accuracy ∈ [0,1], and every row carries a verdict and a
    /// latency. Deliberately NO accuracy floor: a small on-device model under
    /// the book's strict boxed-answer template may legitimately score low —
    /// the report is the artifact, and its number is the thing we do not yet
    /// know. The backend list is a one-element loop on purpose: it is the seam
    /// where a second model slots in if one ever becomes drivable.
    @Test(
        .tags(.device, .heavy),
        .enabled(if: TestEnvironment.runHeavy, Comment(rawValue: TestEnvironment.heavySkipMessage)),
        .enabled(if: TestEnvironment.appleFMUsable, Comment(rawValue: TestEnvironment.appleFMSkipMessage)))
    func evalHarnessDev25ProducesReport() async throws {
        let problems = try MathDataset.dev25()
        let harness = EvalHarness()
        let backends: [(label: String, backend: any TextGenerator)] = [
            ("appleFM", AppleFMBackend()),
        ]

        for (label, backend) in backends {
            let report = try await harness.run(
                backend: backend,
                problems: problems,
                dataset: "dev25",
                promptVariant: .bookDefault,
                sampling: .greedy)

            #expect(report.rows.count == 25, "\(label): one row per dev25 problem")
            #expect(
                report.accuracy >= 0.0 && report.accuracy <= 1.0,
                "\(label): accuracy ∈ [0,1] — no floor asserted, the report is the artifact")
            for row in report.rows {
                // `verdict` is non-optional in the schema; latency is the
                // per-row measurement that must actually have been taken.
                #expect(row.latency > 0, "\(label) row \(row.uniqueID): latency recorded")
            }

            // Persisted via EvalReportStore: the returned report must be
            // loadable back from the store. Match on identifying fields, not
            // whole-struct equality (Date encoding may be lossy), and skip
            // undecodable historical siblings rather than failing on them.
            let savedURLs = try EvalReportStore.listReports()
            let saved = savedURLs.compactMap { try? EvalReportStore.load(from: $0) }
            #expect(saved.contains { $0.backend == report.backend
                                     && $0.dataset == report.dataset
                                     && $0.rows == report.rows },
                    "\(label): report persisted to EvalReportStore")
        }
    }

    /// Plan item 13 — records the greedy dev25 baseline that every later
    /// improvement test measures against (CoT, self-consistency, best-of-N,
    /// refinement), then re-records and asserts append-only semantics:
    /// `records()` grows and the earlier record is unchanged, never
    /// overwritten. An overwritten baseline would quietly redefine what
    /// "improvement" means.
    @Test(
        .tags(.device, .heavy),
        .enabled(if: TestEnvironment.runHeavy, Comment(rawValue: TestEnvironment.heavySkipMessage)),
        .enabled(if: TestEnvironment.appleFMUsable, Comment(rawValue: TestEnvironment.appleFMSkipMessage)))
    func baselineIsRecordedOnce() async throws {
        let problems = try MathDataset.dev25()
        let report = try await EvalHarness().run(
            backend: AppleFMBackend(),
            problems: problems,
            dataset: "dev25",
            promptVariant: .bookDefault,
            sampling: .greedy)

        let baseCount = try Baselines.records(
            backend: .appleFM, dataset: "dev25").count

        let first = BaselineRecord(
            backend: .appleFM,
            dataset: "dev25",
            sampling: .greedy,
            promptVariant: .bookDefault,
            accuracy: report.accuracy,
            avgResponseLength: report.avgResponseLength,
            recordedAt: Date())
        _ = try Baselines.record(first)

        let afterFirst = try Baselines.records(
            backend: .appleFM, dataset: "dev25")
        #expect(afterFirst.count == baseCount + 1, "recording appends exactly one record")
        let persistedFirst = try #require(
            afterFirst.last, "the recorded baseline must be present (oldest first)")
        #expect(persistedFirst.accuracy == first.accuracy, "recorded accuracy round-trips")
        #expect(
            persistedFirst.avgResponseLength == first.avgResponseLength,
            "recorded avgResponseLength round-trips")

        // Re-record: append semantics, never overwrite.
        let second = BaselineRecord(
            backend: .appleFM,
            dataset: "dev25",
            sampling: .greedy,
            promptVariant: .bookDefault,
            accuracy: report.accuracy,
            avgResponseLength: report.avgResponseLength,
            recordedAt: Date())
        _ = try Baselines.record(second)

        let afterSecond = try Baselines.records(
            backend: .appleFM, dataset: "dev25")
        #expect(afterSecond.count == baseCount + 2, "re-recording appends a new dated record")
        #expect(
            afterSecond[baseCount] == persistedFirst,
            "the earlier record is unchanged by re-recording — never overwritten")
    }

    // MARK: - Exercises 3.2–3.4

    /// Exercise 3.2 — `EvalReport.build` computes avgResponseLength over
    /// synthetic rows (lengths 100/200/300, one refused) → exactly 200.
    @Test(.tags(.unit))
    func reportIncludesAvgResponseLength() throws {
        let rows = [
            EvalRow(uniqueID: "synthetic/1", verdict: .correct, extractedAnswer: "1",
                    tokenCount: nil, latency: 0.1, responseLength: 100),
            EvalRow(uniqueID: "synthetic/2", verdict: .correct, extractedAnswer: "2",
                    tokenCount: nil, latency: 0.1, responseLength: 200),
            EvalRow(uniqueID: "synthetic/3", verdict: .refused, extractedAnswer: "",
                    tokenCount: nil, latency: 0.1, responseLength: 300),
        ]
        let started = Date(timeIntervalSince1970: 1_000)
        let report = try EvalReport.build(
            backend: .appleFM,
            promptVariant: .bookDefault,
            sampling: .greedy,
            dataset: "synthetic",
            rows: rows,
            startedAt: started,
            finishedAt: started.addingTimeInterval(60))

        #expect(report.avgResponseLength == 200.0, "(100 + 200 + 300) / 3 == 200 exactly")
        // Accuracy counts only .correct in the numerator with ALL rows in the
        // denominator: the refused row is its own verdict category but is not
        // free — 2 correct of 3 rows.
        #expect(
            abs(report.accuracy - 2.0 / 3.0) < 1e-12,
            "accuracy == 2/3: only .correct in the numerator, all rows in the denominator")
    }

    /// Exercise 3.3 — `MathDataset.load(from:)` accepts any schema-conforming
    /// JSON URL (3 synthetic problems round-trip), and rejects malformed JSON
    /// (missing "answer") with a thrown error.
    @Test(.tags(.unit))
    func mathDatasetLoadsCustomJSON() throws {
        let dir = FileManager.default.temporaryDirectory
        let goodURL = dir.appendingPathComponent("ch03_custom_math_\(UUID().uuidString).json")
        let badURL = dir.appendingPathComponent("ch03_malformed_math_\(UUID().uuidString).json")
        defer {
            try? FileManager.default.removeItem(at: goodURL)
            try? FileManager.default.removeItem(at: badURL)
        }

        let goodJSON = """
        [
          {"problem": "What is 1+1?", "answer": "2", "solution": "1+1=2.", "level": 1, "subject": "Prealgebra", "unique_id": "custom/1"},
          {"problem": "What is 2*3?", "answer": "6", "solution": "2*3=6.", "level": 2, "subject": "Prealgebra", "unique_id": "custom/2"},
          {"problem": "Solve x+1=3.", "answer": "2", "solution": "x=3-1=2.", "level": 3, "subject": "Algebra", "unique_id": "custom/3"}
        ]
        """
        try goodJSON.write(to: goodURL, atomically: true, encoding: .utf8)

        let problems = try MathDataset.load(from: goodURL)
        #expect(problems.count == 3, "all 3 synthetic problems load")
        #expect(
            problems.first == MathProblem(
                problem: "What is 1+1?", answer: "2", solution: "1+1=2.",
                level: 1, subject: "Prealgebra", uniqueID: "custom/1"),
            "fields round-trip through the schema (unique_id → uniqueID)")

        let badJSON = """
        [
          {"problem": "No answer field here", "solution": "s", "level": 2, "subject": "Algebra", "unique_id": "custom/bad"}
        ]
        """
        try badJSON.write(to: badURL, atomically: true, encoding: .utf8)
        do {
            _ = try MathDataset.load(from: badURL)
            Issue.record("loading JSON with a missing \"answer\" field must throw")
        } catch {
            // Expected: the loader validates the schema and rejects the record.
            // (Today the stub throws .unimplemented, which also lands here; the
            // happy-path assertions above keep this test red until load(from:)
            // is implemented.)
        }
    }

    /// Exercise 3.4 — prompt-sensitivity sweep: one harness run per
    /// `PromptVariant` on dev25, one report per variant with accuracy ∈ [0,1].
    /// The sensitivity DIRECTION is analysis, not an assertion: the book
    /// reports no template ≈ +50% relative for its base model, and "Problem:"
    /// vs "Question:" shifting results double digits. Whether Apple's
    /// instruction-tuned model is similarly prompt-fragile is exactly the kind
    /// of thing this scope can answer and the book cannot.
    @Test(
        .tags(.device, .heavy),
        .enabled(if: TestEnvironment.runHeavy, Comment(rawValue: TestEnvironment.heavySkipMessage)),
        .enabled(if: TestEnvironment.appleFMUsable, Comment(rawValue: TestEnvironment.appleFMSkipMessage)))
    func promptSensitivitySweepDev25() async throws {
        let problems = try MathDataset.dev25()
        let harness = EvalHarness()

        var reports: [PromptVariant: EvalReport] = [:]
        for variant in PromptVariant.allCases {
            let report = try await harness.run(
                backend: AppleFMBackend(),
                problems: problems,
                dataset: "dev25",
                promptVariant: variant,
                sampling: .greedy)
            reports[variant] = report
            #expect(report.promptVariant == variant, "\(variant): report tagged with its variant")
            #expect(report.rows.count == 25, "\(variant): one row per dev25 problem")
            #expect(
                report.accuracy >= 0.0 && report.accuracy <= 1.0,
                "\(variant): accuracy ∈ [0,1] — the direction of the shift is analysis, not assertion")
        }
        #expect(
            reports.count == PromptVariant.allCases.count,
            "one report per prompt variant")
    }
}
