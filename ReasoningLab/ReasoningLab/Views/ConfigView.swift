import SwiftUI
import ReasoningKit

/// The experiment's control panel — and its tutorial. Every section explains
/// the idea in plain language before exposing its knobs, because the point of
/// this screen is to teach these techniques, not just to configure them for
/// someone who already knows them. Section headers cite the book chapter the
/// technique comes from; the wording is ours.
struct ConfigView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    /// The heuristic scorer is used by best-of-N, by vote tie-breaking, and
    /// by refinement — explain it exactly when one of those is on.
    private var scorerInUse: Bool {
        model.config.bestOfNEnabled || model.config.refinementEnabled
    }

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            Form {
                Section {
                    Text("Every problem is asked twice. One arm gets a plain, single request — the model as it comes out of the box. The other gets whatever you switch on below. Both answers are graded the same way, so the difference in score is what these techniques are worth.")
                        .font(.callout)
                    NavigationLink {
                        GuideView()
                    } label: {
                        Label("Full guide to every setting", systemImage: "book")
                            .font(.callout)
                    }
                } footer: {
                    Text(HomeView.attribution)
                }

                // MARK: Prompt template

                Section {
                    Picker("Template", selection: $model.config.promptVariant) {
                        Text("Standard (“Question:”)").tag(PromptVariant.bookDefault)
                        Text("Alternate (“Problem:”)").tag(PromptVariant.problemLabel)
                        Text("None — problem text only").tag(PromptVariant.bare)
                    }
                } header: {
                    Text("Prompt wrapper")
                } footer: {
                    Text("The fixed instructions wrapped around each problem, including the request to put the final answer in a box so it can be graded automatically. Small models are famously touchy here — swapping a single word of the wrapper has moved published benchmark scores by double digits. Both arms use whichever you pick, so the comparison stays fair. (Book ch. 3)")
                }

                // MARK: Chain of thought

                Section {
                    Toggle("Chain of thought", isOn: $model.config.cotEnabled)
                    if model.config.cotEnabled {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Instruction added to the prompt")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            TextField("Instruction", text: $model.config.cotPrompt, axis: .vertical)
                                .font(.callout)
                                .lineLimit(1...4)
                        }
                        if model.config.cotPrompt != PromptTemplates.cotInstruction {
                            Button("Restore the standard wording") {
                                model.config.cotPrompt = PromptTemplates.cotInstruction
                            }
                            .font(.footnote)
                        }
                    }
                } header: {
                    Text("Chain of thought")
                } footer: {
                    Text("Asks the model to work through the problem in steps before answering. A model writes one word at a time and has nowhere else to think, so spelling out the steps is what gives it room to work — the difference between doing arithmetic on paper and in your head. Which phrasing works best varies by model, so the wording is yours to edit. (Book ch. 4)")
                }

                // MARK: Self-consistency

                Section {
                    Toggle("Self-consistency", isOn: $model.config.selfConsistencyEnabled)
                    if model.config.selfConsistencyEnabled {
                        Stepper(value: $model.config.sampleCount, in: 3...10) {
                            LabeledContent("Answers to collect", value: "\(model.config.sampleCount)")
                        }
                        Picker("If there's a tie", selection: $model.config.tiebreak) {
                            Text("Count as no answer").tag(Tiebreak.none)
                            Text("Take the earliest").tag(Tiebreak.firstAppearance)
                        }
                        Toggle("Stop early once one answer wins", isOn: $model.config.earlyStopOnMajority)
                        Toggle("Break ties with the scorer", isOn: $model.config.bestOfNEnabled)
                    }
                } header: {
                    Text("Self-consistency (answer voting)")
                } footer: {
                    Text(model.config.selfConsistencyEnabled
                         ? "Asks the same question several times with randomness turned on, then takes the answer that came up most often. The bet: there are many routes to a correct answer but mistakes tend to scatter, so the right answer wins the vote even when no single attempt is reliable. Costs about one full request per answer collected — early stopping quits as soon as the rest can't change the outcome. (Book ch. 4)"
                         : "Asks the same question several times and takes the most common answer. Turn it on to configure. Note this multiplies how long each problem takes. (Book ch. 4)")
                }

                // MARK: Best-of-N (mutually exclusive with voting)

                if !model.config.selfConsistencyEnabled {
                    Section {
                        Toggle("Best-of-N", isOn: $model.config.bestOfNEnabled)
                        if model.config.bestOfNEnabled {
                            Stepper(value: $model.config.bestOfN, in: 2...8) {
                                LabeledContent("Answers to collect", value: "\(model.config.bestOfN)")
                            }
                        }
                    } header: {
                        Text("Best-of-N (pick the best-looking)")
                    } footer: {
                        Text("Also collects several answers, but instead of voting it keeps the single one that scores highest under the rule below. Useful when answers vary in form rather than in value. (Book ch. 5)")
                    }
                }

                // MARK: The scorer — explained where it's actually used

                if scorerInUse {
                    Section {
                        Label("Prefers a properly boxed final answer", systemImage: "1.circle")
                        Label("Then a bare number it can find", systemImage: "2.circle")
                        Label("Then nothing — rambling prose scores lowest", systemImage: "3.circle")
                        Label("Shorter answers edge out longer ones", systemImage: "arrow.down.right.circle")
                    } header: {
                        Text("How the scorer judges an answer")
                    } footer: {
                        Text("The scorer never checks whether the math is right — it can't, that's the grader's job, and the grader only runs afterwards on the answer you've already committed to. It judges the *shape* of a response: a confident, clearly-formatted, reasonably short answer usually reflects a model that stayed on track, while a sprawling one that never commits to a result usually reflects one that didn't. Crude, cheap, and surprisingly useful as a filter. (Book ch. 5)")
                    }
                    .font(.callout)
                }

                // MARK: Self-refinement

                Section {
                    Toggle("Self-refinement", isOn: $model.config.refinementEnabled)
                    if model.config.refinementEnabled {
                        Stepper(value: $model.config.refinementIterations, in: 1...3) {
                            LabeledContent("Critique rounds", value: "\(model.config.refinementIterations)")
                        }
                    }
                } header: {
                    Text("Self-refinement (revise the answer)")
                } footer: {
                    Text("Once an answer is chosen, the model is shown its own work, asked what's wrong with it, then asked to rewrite it using that critique. The rewrite is kept only if it doesn't score worse, so a bad revision can't undo a good answer. The honest caveat: the model is marking its own homework, and its critiques are sometimes wrong yet still nudge it toward a fix. Adds two requests per round. (Book ch. 5)")
                }

                // MARK: Randomness

                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        LabeledContent("Temperature",
                                       value: String(format: "%.1f", model.config.temperature))
                        Slider(value: $model.config.temperature, in: 0.1...1.5, step: 0.1)
                        Text("Lower sticks to the model's first instinct; higher explores more.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        LabeledContent("Top-p", value: String(format: "%.2f", model.config.topP))
                        Slider(value: $model.config.topP, in: 0.5...1.0, step: 0.05)
                        Text("Ignores the least likely words before choosing, so variety never becomes nonsense.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Randomness")
                } footer: {
                    Text(multiSampleActive
                         ? "Left alone, the model always picks its single most likely next word, so asking twice gives the identical answer — useless when you want several attempts to compare. These two dials introduce controlled randomness so each attempt can explore a different route. They apply only to the techniques above that collect multiple answers; the plain arm always runs without randomness. Standard starting points are 0.8 and 0.90."
                         : "These dials add controlled randomness so repeated attempts differ from each other. Nothing you have switched on collects multiple answers, so they have no effect right now — turn on self-consistency or best-of-N to use them.")
                }

                // MARK: Budget

                Section {
                    Picker("Response limit", selection: $model.config.maxNewTokens) {
                        Text("Short (256)").tag(256)
                        Text("Medium (512)").tag(512)
                        Text("Long (1024)").tag(1024)
                        Text("Very long (2048)").tag(2048)
                    }
                } header: {
                    Text("Response length limit")
                } footer: {
                    Text("The most the model may write per reply, counted in tokens — chunks of a few characters each. Set it too low and step-by-step reasoning gets cut off before it reaches an answer, which scores as wrong; set it high and every problem takes longer. Replies that hit the limit are flagged in the results, so you can tell running out of room from getting it wrong.")
                }

                Section {
                    Button(role: .destructive) {
                        model.resetConfigToBookDefaults()
                    } label: {
                        Text("Reset to Defaults")
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            .navigationTitle("Enhancements")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    NavigationLink {
                        GuideView()
                    } label: {
                        Label("Guide", systemImage: "questionmark.circle")
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    /// Whether anything enabled actually asks the model more than once.
    private var multiSampleActive: Bool {
        model.config.selfConsistencyEnabled || model.config.bestOfNEnabled
    }
}
