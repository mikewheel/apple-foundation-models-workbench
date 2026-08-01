import SwiftUI

/// Plain-language explanations of every knob in the app, for someone
/// technical who isn't steeped in LLM jargon. Original wording throughout —
/// the concepts come from the reasoning-model literature, the phrasing here
/// is ours.
struct GuideView: View {
    var body: some View {
        List {
            Section {
                Text(HomeView.attribution)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            ForEach(GuideEntry.all) { entry in
                Section {
                    Text(entry.body)
                        .font(.callout)
                        .foregroundStyle(.primary)
                    if let cost = entry.cost {
                        Label(cost, systemImage: "clock")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Label(entry.title, systemImage: entry.icon)
                        .font(.subheadline.weight(.semibold))
                        .textCase(nil)
                }
            }
        }
        .navigationTitle("What the Knobs Do")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct GuideEntry: Identifiable {
    let title: String
    let icon: String
    let body: String
    var cost: String?

    var id: String { title }

    static let all: [GuideEntry] = [
        GuideEntry(
            title: "What a run actually does",
            icon: "flag.checkered",
            body: """
            Every problem is asked twice, of the same on-device model. The \
            "out of the box" arm makes one plain request and takes whatever \
            comes back. The "enhanced" arm runs whichever techniques you've \
            switched on. Both answers are then graded the same way, by code — \
            no human judging, no model judging itself. The gap between the \
            two scores is the whole experiment: it's how much the techniques \
            are worth on this model, on this phone.
            """),

        GuideEntry(
            title: "How answers are graded",
            icon: "checkmark.seal",
            body: """
            The prompt asks the model to put its final answer in a box \
            (\\boxed{…}). The grader pulls out that boxed value — or, if the \
            model forgot the box, the last number it mentioned — and checks \
            mathematical equivalence against the expected answer, not just \
            matching text: 28/6 counts as 14/3, 0.5 counts as 1/2, √8 counts \
            as 2√2. A response the model declines to give is recorded as \
            "refused", separately from "incorrect", so safety filters never \
            masquerade as math mistakes. The grading code agrees with the \
            book's reference implementation on every recorded test case.
            """),

        GuideEntry(
            title: "Prompt template",
            icon: "text.quote",
            body: """
            The fixed instructions wrapped around every problem. Small models \
            are surprisingly touchy about this wrapper — the book measured \
            double-digit accuracy swings from changing a single word of it \
            ("Question:" vs "Problem:"), and its model actually did better \
            with no template at all. The three options here let you test \
            whether Apple's model shares that fragility. Both arms use the \
            same template, so the comparison stays fair.
            """),

        GuideEntry(
            title: "Chain of thought",
            icon: "list.number",
            body: """
            Appends one instruction asking the model to reason step by step \
            before answering. Why it helps: a model produces its answer one \
            word at a time, so any "thinking" has to happen in the text \
            itself — writing out intermediate steps gives it working space, \
            like doing arithmetic on paper instead of in your head. The \
            wording is editable because which phrasing works best varies by \
            model; the default is the one the book's author landed on.
            """,
            cost: "Longer responses — slower per problem, more battery."),

        GuideEntry(
            title: "Sampling: temperature, top-p, seed",
            icon: "dice",
            body: """
            By default a model always picks its single most likely next word \
            ("greedy") — same question, same answer, every time. Sampling \
            adds controlled randomness so repeated asks explore different \
            solution paths. Temperature is the amount of randomness: low \
            values stay close to the model's first choice, high values \
            wander. Top-p trims the long tail of unlikely words before \
            rolling the dice, so "random" never means "nonsense". The seed \
            fixes the dice rolls so a run can be reproduced exactly. These \
            settings feed the sampled techniques below; the baseline arm \
            stays greedy on purpose.
            """),

        GuideEntry(
            title: "Self-consistency",
            icon: "person.3",
            body: """
            Ask the same question k times with sampling on, extract each \
            final answer, and let them vote. The idea: there are many ways \
            to reason toward the right answer but the wrong answers tend to \
            scatter, so the correct one shows up as the most common vote \
            even when no single attempt is trustworthy. Ties can either \
            count as "no answer" (strict) or go to the earliest of the tied \
            answers. Early stop quits asking once one answer already has an \
            unbeatable majority — same result, fewer calls.
            """,
            cost: "Roughly k times the calls, time, and battery of a single ask."),

        GuideEntry(
            title: "Best-of-N and the heuristic score",
            icon: "trophy",
            body: """
            Generate N candidate answers, keep the one a simple scoring rule \
            likes best. The rule never checks the math — it can't — it just \
            rewards the shape of a good answer: a properly boxed result \
            scores highest, a bare number less, rambling prose nothing, and \
            shorter answers edge out longer ones. Crude, but it filters out \
            the attempts that ran off the rails. When self-consistency is \
            also on, this score serves as the tie-breaker instead.
            """,
            cost: "N times the calls of a single ask."),

        GuideEntry(
            title: "Self-refinement",
            icon: "arrow.triangle.2.circlepath",
            body: """
            After an answer is chosen, the model is shown its own work and \
            asked for a short critique, then asked to revise using that \
            critique. The revision only replaces the original if its \
            heuristic score doesn't drop — so a bad rewrite can't undo a \
            good answer. The honest caveat: the model is grading its own \
            homework, and its critiques can be partly wrong yet still nudge \
            the fix in the right direction. Whether that nets out positive \
            is exactly what a run measures.
            """,
            cost: "Two extra calls per round (critique + revision)."),

        GuideEntry(
            title: "Response cap",
            icon: "ruler",
            body: """
            The most the model may write per reply, in tokens (word \
            fragments — a token is a few characters). Too low and chain of \
            thought gets cut off mid-derivation, which usually means no \
            boxed answer and a zero. Higher caps are safer for hard \
            problems but slower everywhere. Responses that hit the cap are \
            flagged in the results so you can tell "ran out of room" from \
            "got it wrong".
            """),

        GuideEntry(
            title: "The metrics",
            icon: "gauge.with.dots.needle.67percent",
            body: """
            Accuracy is correct-over-attempted for each arm. Speed is \
            reported as characters per second rather than tokens per second \
            — Apple's API keeps token counts private, and we'd rather show \
            a true number in odd units than a made-up one in familiar \
            units. Model calls counts every request the run made (the \
            enhanced arm makes several per problem). Battery and thermal \
            state are sampled during the run; on the simulator battery \
            isn't reported. Long runs are honest stress tests — expect the \
            phone to run warm, and keep it plugged in for the full 500.
            """),

        GuideEntry(
            title: "Reading a drill-down",
            icon: "doc.text.magnifyingglass",
            body: """
            Each problem's page shows the question and expected answer \
            typeset properly, then both arms' full responses with their \
            verdicts and what the grader extracted. The enhanced side also \
            lists what the pipeline did — how many samples, the vote tally, \
            whether a revision was accepted. When the two arms disagree, \
            this is where you find out why; the "Arms differ" filter on the \
            results screen jumps straight to those.
            """),
    ]
}

#Preview {
    NavigationStack { GuideView() }
}
