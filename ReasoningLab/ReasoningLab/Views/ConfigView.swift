import SwiftUI
import ReasoningKit

/// The tightly-scoped hyperparameter menu — exactly the knobs the book turns,
/// nothing else. Every control names its chapter so the demo doubles as a map
/// of the book.
struct ConfigView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            Form {
                Section {
                    Picker("Template", selection: $model.config.promptVariant) {
                        Text("Book default (“Question:”)").tag(PromptVariant.bookDefault)
                        Text("“Problem:” variant").tag(PromptVariant.problemLabel)
                        Text("Bare (no template)").tag(PromptVariant.bare)
                    }
                } header: {
                    Text("Prompt template — book §3.9")
                } footer: {
                    Text("The book found its base model wildly prompt-sensitive: no template ≈ +50% relative, and “Problem:” vs “Question:” shifted results double digits. Both arms use this template; only the enhancements differ.")
                }

                Section {
                    Toggle("Chain of thought", isOn: $model.config.cotEnabled)
                    if model.config.cotEnabled {
                        TextField("Instruction", text: $model.config.cotPrompt, axis: .vertical)
                            .font(.callout.monospaced())
                            .lineLimit(2...4)
                        if model.config.cotPrompt != PromptTemplates.cotInstruction {
                            Button("Restore the book's wording") {
                                model.config.cotPrompt = PromptTemplates.cotInstruction
                            }
                            .font(.footnote)
                        }
                    }
                } header: {
                    Text("Chain of thought — book §4.2")
                } footer: {
                    Text("Appended to the enhanced arm's prompt. The book's wording (“Explain step by step.”) beat the classic “Let's think step by step.” in its experiments — edit it and find out for this model.")
                }

                Section {
                    Toggle("Self-consistency", isOn: $model.config.selfConsistencyEnabled)
                    if model.config.selfConsistencyEnabled {
                        Stepper(value: $model.config.sampleCount, in: 3...10) {
                            LabeledContent("Samples (k)", value: "\(model.config.sampleCount)")
                        }
                        Picker("Tie handling", selection: $model.config.tiebreak) {
                            Text("No answer on ties (book)").tag(Tiebreak.none)
                            Text("First appearance (Ex. 4.3)").tag(Tiebreak.firstAppearance)
                        }
                        Toggle("Early stop on majority (Ex. 4.4)", isOn: $model.config.earlyStopOnMajority)
                        Toggle("Heuristic scorer breaks ties (Ex. 5.1)", isOn: $model.config.bestOfNEnabled)
                    }
                } header: {
                    Text("Self-consistency — book §4.6")
                } footer: {
                    Text("Samples k answers (temperature \(model.config.temperature, format: .number.precision(.fractionLength(1))), top-p \(model.config.topP, format: .number.precision(.fractionLength(2)))), pools them by normalized answer, majority wins. Costs ≈k× the time per problem; early stop claws some of that back.")
                }

                if !model.config.selfConsistencyEnabled {
                    Section {
                        Toggle("Best-of-N", isOn: $model.config.bestOfNEnabled)
                        if model.config.bestOfNEnabled {
                            Stepper(value: $model.config.bestOfN, in: 2...8) {
                                LabeledContent("Candidates (N)", value: "\(model.config.bestOfN)")
                            }
                        }
                    } header: {
                        Text("Best-of-N — book §5.2 / Ex. 5.2")
                    } footer: {
                        Text("Samples N answers and keeps the one the heuristic scorer likes best: boxed beats bare number beats prose, brevity breaks ties.")
                    }
                }

                Section {
                    Toggle("Self-refinement", isOn: $model.config.refinementEnabled)
                    if model.config.refinementEnabled {
                        Stepper(value: $model.config.refinementIterations, in: 1...3) {
                            LabeledContent("Rounds", value: "\(model.config.refinementIterations)")
                        }
                    }
                } header: {
                    Text("Self-refinement — book §5.7")
                } footer: {
                    Text("The model critiques its own answer, then revises it; a revision is kept only when the heuristic score doesn't regress. Runs after the other techniques pick an answer. Adds 2 calls per round.")
                }

                Section {
                    LabeledContent("Temperature") {
                        Slider(value: $model.config.temperature, in: 0.1...1.5, step: 0.1)
                            .frame(width: 160)
                    }
                    LabeledContent(String(format: "%.1f", model.config.temperature)) {
                        Text("book default 0.8").font(.footnote).foregroundStyle(.secondary)
                    }
                    LabeledContent("Top-p") {
                        Slider(value: $model.config.topP, in: 0.5...1.0, step: 0.05)
                            .frame(width: 160)
                    }
                    LabeledContent(String(format: "%.2f", model.config.topP)) {
                        Text("book default 0.9").font(.footnote).foregroundStyle(.secondary)
                    }
                    Picker("Response cap", selection: $model.config.maxNewTokens) {
                        Text("256 tokens").tag(256)
                        Text("512 tokens").tag(512)
                        Text("1024 tokens").tag(1024)
                        Text("2048 tokens (book)").tag(2048)
                    }
                } header: {
                    Text("Sampling — book §4.3–4.5, Listing 4.17")
                } footer: {
                    Text("These knobs pass straight through to Apple's GenerationOptions — the sampler itself is Apple's, seeded per sample with the book's seed+i+1 rule so runs are repeatable.")
                }

                Section {
                    Button("Reset everything to the book's defaults", role: .destructive) {
                        model.resetConfigToBookDefaults()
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
}
