"""Static verification for first-person answer voice (jingyi-first-person-answers).

Static only: does NOT compile or run Swift/XCTest; does NOT connect to any network.
Checks:
  1. Required files exist.
  2. systemPrompt preserves v1.2 docs/05 §2 verbatim prefix + appends FIRST-PERSON VOICE rules.
  3. Source policy / output tags / length rules remain unchanged.
  4. QUESTION and STATEMENT task instructions both require first person singular (我/我的, I/my).
  5. AnswerPresentation first-person display fallback + AIAnswerColumn usage.
  6. Required test methods exist; total test method count grew.
"""
from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
PASS: list[str] = []
FAIL: list[str] = []


def check(name: str, condition: bool, detail: str = "") -> None:
    if condition:
        PASS.append(name)
        print(f"PASS  {name}")
    else:
        FAIL.append(name)
        print(f"FAIL  {name}" + (f" — {detail}" if detail else ""))


def read(path: Path) -> str:
    return path.read_text(encoding="utf-8")


REQUIRED = [
    ROOT / "JingYi/AI/AnswerPromptBuilder.swift",
    ROOT / "JingYi/Domain/AnswerPresentation.swift",
    ROOT / "JingYi/UI/Runtime/AIAnswerColumn.swift",
    ROOT / "JingYiTests/AnswerPromptBuilderTests.swift",
    ROOT / "JingYiTests/AnswerPresentationTests.swift",
]
check("required first-person source/test files exist", all(path.exists() for path in REQUIRED))

builder = read(REQUIRED[0])
presentation = read(REQUIRED[1])
column = read(REQUIRED[2])
builder_tests = read(REQUIRED[3])
presentation_tests = read(REQUIRED[4])

# ---- docs/05 §2 verbatim prefix + override ----
docs_path = ROOT / "JingYi-iPad-Framework-v1.2/JingYi-iPad-Framework/docs/05-prompts-and-parsing.md"
docs_text = read(docs_path) if docs_path.exists() else ""
heading = "## 2. System Prompt（原样使用）"
prompt_lines: list[str] = []
heading_index = docs_text.find(heading)
if heading_index != -1:
    after = docs_text[heading_index:]
    fence_start = after.find("```text\n")
    if fence_start != -1:
        content_start = fence_start + len("```text\n")
        fence_end = after.find("\n```", content_start)
        if fence_end != -1:
            prompt_lines = after[content_start:fence_end].split("\n")
expected_system_prompt = "\n".join(prompt_lines)

marker = 'static let systemPrompt = """\n'
start = builder.find(marker)
swift_prompt = ""
if start != -1:
    content_start = start + len(marker)
    end = builder.find('\n"""', content_start)
    if end != -1:
        swift_prompt = builder[content_start:end]

check(
    "systemPrompt preserves v1.2 docs/05 §2 verbatim and appends FIRST-PERSON VOICE",
    bool(expected_system_prompt)
    and swift_prompt.startswith(expected_system_prompt + "\nFIRST-PERSON VOICE — first person singular, required for both QUESTION and STATEMENT:"),
    f"swift_len={len(swift_prompt)} docs_len={len(expected_system_prompt)}",
)

check(
    "systemPrompt first-person rules cover 我/我的, I/my, examples, both tasks, no invented facts, faithful prepared content",
    all(token in swift_prompt for token in (
        "FIRST-PERSON VOICE",
        "first person singular, required for both QUESTION and STATEMENT",
        '"我" or "我的"',
        '"I" or "my"',
        "我认为…",
        "我的理解是…",
        "I think…",
        "My answer is…",
        "Do NOT invent personal experiences, anecdotes, facts, numbers, or citations",
        "stay faithful to the candidate's original meaning, facts, numbers, names, and qualifications",
        "Apply the same first person singular voice to both QUESTION and STATEMENT tasks.",
    )),
)

check(
    "source policy / output tags / length rules unchanged",
    all(token in swift_prompt for token in (
        "ANSWER SOURCE POLICY — follow this order strictly:",
        "1. PREPARED CONTENT candidates have the highest priority.",
        "Never force an irrelevant candidate into the answer.",
        "OUTPUT FORMAT — output ONLY the following four tagged blocks, in this exact order.",
        "<use>prepared|mixed|general</use>",
        "<sources>comma-separated candidate IDs (for example P1,P3), or none</sources>",
        "<zh>Simplified Chinese answer...</zh>",
        "<en>English answer...</en>",
        "for a QUESTION, 1–3 short sentences (at most 2 short paragraphs); for a STATEMENT, 1–2 short sentences giving the key point.",
        "sources may list only candidate IDs that actually appear above.",
    )),
)

check(
    "QUESTION and STATEMENT task instructions both require first-person singular (我/我的, I/my)",
    builder.count("Use the first person singular in both languages") == 2
    and builder.count("Do not invent personal experiences, facts, numbers, or citations.") == 2
    and 'with \\"我\\" or \\"我的\\"' in builder
    and 'with \\"I\\" or \\"my\\"' in builder
    and builder.count("as your own direct response") == 2,
)

check(
    "AnswerPresentation exposes first-person display fallback",
    all(token in presentation for token in (
        'static let chineseFirstPersonPrefix = "我认为："',
        'static let englishFirstPersonPrefix = "I think: "',
        "static func firstPersonChinese(_ text: String) -> String",
        "static func firstPersonEnglish(_ text: String) -> String",
        'if trimmed.contains("我") { return trimmed }',
        "private static func containsEnglishFirstPerson(_ text: String) -> Bool",
        "split(whereSeparator: { !$0.isLetter })",
        'String($0) == "i" || String($0) == "my"',
        "guard !trimmed.isEmpty else { return text }",
        "chineseFirstPersonPrefix + trimmed",
        "englishFirstPersonPrefix + trimmed",
    )),
)

check(
    "AIAnswerColumn renders first-person fallback without changing tags/parser/pipeline",
    "Text(AnswerPresentation.firstPersonChinese(answer.chinese))" in column
    and "Text(AnswerPresentation.firstPersonEnglish(answer.english))" in column
    and "Text(answer.chinese)" not in column
    and "Text(answer.english)" not in column
    and "firstPerson" not in read(ROOT / "JingYi/AI/AnswerTagParser.swift")
    and "firstPerson" not in read(ROOT / "JingYi/AI/AnswerPipeline.swift"),
)

check(
    "AnswerPromptBuilderTests assert first-person rules and both task instructions",
    "func testBothTaskInstructionsRequireFirstPersonSingular()" in builder_tests
    and "FIRST-PERSON VOICE" in builder_tests
    and 'instruction.contains("first person singular")' in builder_tests
    and 'instruction.contains("\\"我\\" or \\"我的\\"")' in builder_tests
    and 'instruction.contains("\\"I\\" or \\"my\\"")' in builder_tests,
)

check(
    "AnswerPresentationTests cover first-person fallback preservation and no duplication",
    "func testFirstPersonFallbackPreservesFactsAndDoesNotDuplicateExistingFirstPerson()" in presentation_tests
    and 'let chineseThirdPerson = "有丝分裂产生两个体细胞。"' in presentation_tests
    and '"我认为：有丝分裂产生两个体细胞。"' in presentation_tests
    and 'let englishThirdPerson = "Mitosis produces two body cells."' in presentation_tests
    and '"I think: Mitosis produces two body cells."' in presentation_tests
    and 'AnswerPresentation.firstPersonEnglish("I think mitosis produces two body cells.")' in presentation_tests
    and 'AnswerPresentation.firstPersonEnglish("My answer is that mitosis produces two body cells.")' in presentation_tests
    and 'hasSuffix(englishThirdPerson)' in presentation_tests,
)

all_test_methods = 0
for path in (ROOT / "JingYiTests").rglob("*.swift"):
    all_test_methods += len(re.findall(r"\bfunc\s+test[A-Za-z0-9_]+\s*\(", read(path)))
check(
    "total Swift test method count grew to at least 492",
    all_test_methods >= 492,
    f"found {all_test_methods}",
)

print()
print(f"{len(PASS)} passed, {len(FAIL)} failed (Swift test methods discovered: {all_test_methods})")
if FAIL:
    print("FAILED CHECKS:")
    for name in FAIL:
        print(f"  - {name}")
    sys.exit(1)
print("ALL FIRST-PERSON ANSWERS STATIC CHECKS PASSED (static only; Xcode build / XCTest NOT run)")
