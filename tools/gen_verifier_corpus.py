"""Generate verifier_corpus.json by running the book's own grade_answer.

The (model_answer, ground_truth) pairs feed through extract_final_candidate
first when they look like full model responses (contain \\boxed or prose),
mirroring how the harness uses the pipeline: verdict = grade(extract(text), gt).
For bare-answer pairs we grade directly — both paths appear in real use.
"""
import json
import pathlib
import sys

sys.path.insert(0, str(pathlib.Path(__file__).parent))
from book_verifier import extract_final_candidate, grade_answer  # noqa: E402

# (model_response_or_answer, ground_truth, extract_first)
CASES = [
    # --- plan/unit-test pins ---
    ("28/6", "14/3", False),
    ("0.5", "1/2", False),
    ("14/3.", "14/3", False),
    ("( 3, \\frac{\\pi}{2} )", "(3,pi/2)", False),
    ("10", "14/3", False),
    ("1/3", "2/3", False),
    # --- fractions ---
    ("\\dfrac{14}{3}", "14/3", False),
    ("\\tfrac{1}{2}", "0.5", False),
    ("$\\frac{7}{8}$", "7/8", False),
    ("\\frac{14}{3}", "\\frac{28}{6}", False),
    ("-\\frac{2}{3}", "-2/3", False),
    ("\\frac 1 2", "1/2", False),
    ("2/4", "1/2", False),
    ("6/4", "3/2", False),
    ("14/3", "4.666666666666667", False),
    ("1 1/2", "3/2", False),
    ("2 3/4", "11/4", False),
    # --- decimals / integers ---
    ("42", "42", False),
    ("42.0", "42", False),
    ("042", "42", False),
    ("3.140", "3.14", False),
    (".5", "0.5", False),
    ("-0", "0", False),
    ("2.25", "9/4", False),
    ("0.1", "1/10", False),
    ("0.333", "1/3", False),           # finite decimal is NOT a third
    ("1e3", "1000", False),
    ("2.5e-2", "0.025", False),
    # --- thousands separators ---
    ("1,234", "1234", False),
    ("1,234,567", "1234567", False),
    ("12,34", "1234", False),          # not a valid separator position
    # --- degrees / superscripts / percent ---
    ("45^\\circ", "45", False),
    ("45^{\\circ}", "45", False),
    ("45°", "45", False),
    ("x²", "x**2", False),
    ("3²", "9", False),
    ("2⁻¹", "1/2", False),
    ("50\\%", "50", False),
    ("50%", "50", False),
    # --- sqrt / powers / pi ---
    ("\\sqrt{2}", "sqrt(2)", False),
    ("\\sqrt 2", "sqrt(2)", False),
    ("\\sqrt{8}", "2\\sqrt{2}", False),
    ("2^{10}", "1024", False),
    ("2**10", "1024", False),
    ("\\pi", "pi", False),
    ("2\\pi", "2pi", False),
    ("\\frac{\\pi}{2}", "pi/2", False),
    ("\\frac{3\\pi}{2}", "3pi/2", False),
    ("pi/2", "1.5707963", False),      # symbolic vs decimal approx: not equal
    # --- tuples / lists / intervals ---
    ("(1, 2)", "(1,2)", False),
    ("(1,2)", "(2,1)", False),
    ("[1, 2]", "(1,2)", False),
    ("(0.5, 4)", "(1/2, 4)", False),
    ("(1, 2, 3)", "(1, 2)", False),
    ("(3, \\pi/2)", "(3,pi/2)", False),
    ("\\left( 3, \\frac{\\pi}{2} \\right)", "(3,pi/2)", False),
    # --- text-ish / MC labels / wrappers ---
    ("\\text{[\\frac{14}{3}]}", "14/3", False),
    ("A. 5", "5", False),
    ("c: 3", "3", False),
    ("\\(x+1\\)", "x+1", False),
    ("east", "east", False),
    ("East", "east", False),
    ("east", "west", False),
    ("\\text{east}", "east", False),
    ("x+1", "1+x", False),
    ("2x", "2*x", False),
    ("(x+1)**2", "x**2+2x+1", False),
    # --- empty / garbage / guards ---
    ("", "42", False),
    ("42", "", False),
    ("x+" * 2500, "x+" * 2500, False), # >2000 chars, identical strings
    ("x+" * 2500, "14/3", False),
    ("no numbers here at all", "14/3", False),
    # --- full model responses through extraction first ---
    ("The area is \\boxed{\\dfrac{14}{3}} square units.", "14/3", True),
    ("First \\boxed{1}, but actually \\boxed{2}.", "2", True),
    ("So the result is \\boxed{ 14/3. }", "14/3", True),
    ("The answer is 28/6 after simplifying.", "14/3", True),
    ("It equals 1,234 in total.", "1234", True),
    ("I think the answer is about 4.67", "14/3", True),
    ("The point is \\boxed{\\left( 3, \\frac{\\pi}{2} \\right)}.", "(3,pi/2)", True),
    ("The answer is $\\boxed{45^\\circ}$.", "45", True),
    ("\\boxed{50\\%} of the total.", "50", True),
    ("No box, no digits, just prose.", "just prose", True),
    ("Unbalanced \\boxed{14/3 so fall back to 14/3 anyway", "14/3", True),
    ("\\boxed{}", "", True),
    # --- probed boundary semantics (arbitrated against sympy directly) ---
    ("( 3, \\frac{\\pi}{2} )", "\\left( 3, \\frac{\\pi}{2} \\right)", False),
    ("\\frac{1}{\\sqrt{2}}", "\\frac{\\sqrt{2}}{2}", False),
    ("\\frac{x+1}{2}", "(x+1)/2", False),
    ("sqrt(2)/2", "1/sqrt(2)", False),
    ("2sqrt(2)", "sqrt(8)", False),
    ("sqrt(12)", "2sqrt(3)", False),
    ("sqrt(2)sqrt(2)", "2", False),
    ("-sqrt(2)", "-1*sqrt(2)", False),
    ("x=5", "5", False),
    ("5x", "5*x", False),
    ("(x+1)(x-1)", "x**2-1", False),
    ("\\frac{3}{2}\\pi", "3pi/2", False),
    ("1/2 + 1/3", "5/6", False),
    ("|-3|", "3", False),
    ("3!", "6", False),
    ("11:4", "11/4", False),
    ("2^{x}", "2**x", False),
]

rows = []
for model, truth, extract_first in CASES:
    candidate = extract_final_candidate(model) if extract_first else model
    rows.append({
        "model_answer": model,
        "ground_truth": truth,
        "verdict": bool(grade_answer(candidate, truth)),
        "extract_first": extract_first,
    })

out = pathlib.Path(sys.argv[1])
out.write_text(json.dumps(rows, ensure_ascii=False, indent=1))
true_n = sum(r["verdict"] for r in rows)
print(f"{len(rows)} cases -> {out} ({true_n} true / {len(rows) - true_n} false)")
for r in rows:
    print(("T" if r["verdict"] else "F"), repr(r["model_answer"][:48]), "|", repr(r["ground_truth"][:30]))
