# Test fixtures (JSON goldens)

Recorded on the Mac by `tools/record_fixtures.py` (plan §3), which uses the
book's own pip package (`reasoning-from-scratch`) and the exported Core AI
artifact as reference implementations. `.parity` tests skip cleanly while a
fixture is absent, naming the recording command.

Expected files:

| File | Records | Reference |
|---|---|---|
| `tokenizer_cases.json` | ~30 strings → exact token IDs (base + reasoning variants) | book `Qwen3Tokenizer` |
| `verifier_corpus.json` | ~200 (model_answer, ground_truth, verdict) triples | book `grade_answer` |
| `greedy_golden_qwen3base.json` | prompt → first 32 greedy token IDs | exported `.aimodel` on Mac (never PyTorch bf16 — plan §6.1) |
| `logprob_golden.json` | (prompt, answer) → mean + summed answer logprobs | exported `.aimodel` on Mac |
| `sft_render_fixture.json` | one ch. 8 example fully rendered → token IDs + prompt_len | book chat-template pipeline |
| `split_indices.json` | ch. 8 train/val split as explicit indices | book `random.Random(123)` shuffle (DIVERGENCE D-002) |
| `training_metrics_sample.csv` | short GRPO metrics CSV in the book's schema | book ch. 6/7 training loop |
| `think_tag_tokens.json` | reasoning tokenizer's single-token think-tag IDs | book §7.4 |
| `tokenizer.json` / `tokenizer_reasoning.json` | the raw HF tokenizer files (base / reasoning variants), copied verbatim | exported bundle |
| `val_loss_golden.json` | base-model mean answer-only CE over 3 validation examples | exported `.aimodel` on Mac |
| `math500_test.json` / `dev25.json` | datasets (bundled as ReasoningKit *source* resources once downloaded) | MATH-500 (MIT license) |

Schema structs live in `../Support/Fixtures.swift` and must stay in sync with
`tools/record_fixtures.py`.
