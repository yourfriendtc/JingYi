import XCTest
@testable import JingYi

final class QuestionDetectorTests: XCTestCase {

    private func assertQuestion(
        _ english: String,
        _ chinese: String = "",
        expected: Bool,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(
            QuestionDetector.isQuestion(english: english, chinese: chinese),
            expected,
            "english=\(english) chinese=\(chinese)",
            file: file,
            line: line
        )
    }

    // MARK: - 规则 1：问号

    func testEnglishQuestionMark() {
        assertQuestion("What is the difference between mitosis and meiosis?", expected: true)
        assertQuestion("Mitochondria are the powerhouses of the cell?   ", expected: true)
        assertQuestion("So why does the brain replay these patterns at night?", expected: true)
    }

    func testChineseFullWidthQuestionMarkOnly() {
        assertQuestion("This is a statement.", "这是一个陈述？", expected: true)
        assertQuestion("This is a statement.", "这是一个陈述?", expected: false)
        assertQuestion("This is a statement.", " 这是一个陈述？ ", expected: true)
    }

    // MARK: - 规则 2：wh 词 / 助动词

    func testWhWordsWithoutPunctuation() {
        assertQuestion("how do plants make food", expected: true)
        assertQuestion("what is ATP", expected: true)
        assertQuestion("why does sleep matter", expected: true)
        assertQuestion("where is the mitochondria", expected: true)
        assertQuestion("when does photosynthesis happen", expected: true)
        assertQuestion("who wrote Hamlet", expected: true)
        assertQuestion("whom did they ask", expected: true)
        assertQuestion("whose book is this", expected: true)
        assertQuestion("which stage produces ATP", expected: true)
        assertQuestion("  How does meiosis differ from mitosis", expected: true)
    }

    func testAuxiliaryVerbs() {
        let questions = [
            "do cells need ATP",
            "does meiosis produce gametes",
            "did you finish the reading",
            "is mitosis a type of cell division",
            "are mitochondria organelles",
            "was the homework due today",
            "were there any questions",
            "can plants make sugar",
            "could you repeat that",
            "should we review chapter four",
            "would photosynthesis work in the dark",
            "will this be on the exam",
            "shall we begin",
            "may I ask a question",
            "might this be important",
            "have you read the notes",
            "has the class started",
            "had they finished before the bell"
        ]
        for question in questions {
            assertQuestion(question, expected: true)
        }
    }

    func testWordBoundaryPreventsFalsePositives() {
        // 以 wh/助动词字母开头但不是完整单词
        assertQuestion("issue number three is on the board.", expected: false)
        assertQuestion("dog owners should walk their pets.", expected: false)
        assertQuestion("whales are mammals.", expected: false)
        assertQuestion("island ecosystems are fragile.", expected: false)
        assertQuestion("discovery of DNA changed biology.", expected: false)
        assertQuestion("hire more staff next year.", expected: false)
        assertQuestion("winner of the tournament.", expected: false)
        assertQuestion("whatever happens, stay calm.", expected: false)
    }

    // MARK: - 规则 3：请求/祈使句

    func testRequestOpeners() {
        let requests = [
            "Explain the difference between mitosis and meiosis.",
            "Describe how photosynthesis works.",
            "Define osmosis in your own words.",
            "Tell us about cellular respiration.",
            "Tell me why ATP matters.",
            "Give an example of a prokaryotic cell.",
            "Compare mitosis and meiosis.",
            "Contrast diffusion and osmosis.",
            "Discuss the role of the hippocampus in memory.",
            "Answer the question on the board.",
            "Solve for the number of chromosomes.",
            "Calculate the energy yield.",
            "Show how the Calvin cycle uses ATP."
        ]
        for request in requests {
            assertQuestion(request, expected: true)
        }
    }

    func testRequestPrefixNeedsWordBoundary() {
        assertQuestion("Explanations are at the end of the chapter.", expected: false)
        assertQuestion("Tell users to save their work.", expected: false)
        assertQuestion("Answers will be posted tomorrow.", expected: false)
        assertQuestion("Defined terms are listed below.", expected: false)
    }

    // MARK: - 规则 4：短语

    func testPhrases() {
        let phraseQuestions = [
            "Let me see if there are any questions before we move on.",
            "Does anyone know the answer",
            "I wonder who can tell me the function of the mitochondria.",
            "Can someone summarize the reading",
            "Could someone open the window",
            "Do you know what the Calvin cycle does",
            "What do you think about this result",
            "Please answer with one sentence.",
            "Please explain your reasoning.",
            "Question: what is osmosis"
        ]
        for question in phraseQuestions {
            assertQuestion(question, expected: true)
        }
    }

    // MARK: - 反例（docs/01 §4.3 / §5）

    func testStatementsAreNotQuestions() {
        assertQuestion(
            "Mitochondria are the powerhouses of the cell and produce most of the cell's ATP.",
            "线粒体是细胞的能量工厂。",
            expected: false
        )
        assertQuestion(
            "Photosynthesis converts light energy into chemical energy.",
            "光合作用把光能转化为化学能。",
            expected: false
        )
        assertQuestion("I know what happened.", "我知道发生了什么。", expected: false)
        assertQuestion("I don't know why he left.", "我不知道他为什么离开。", expected: false)
        assertQuestion("Nobody told me when the exam was.", "没人告诉我考试是什么时候。", expected: false)
        assertQuestion("She asked where the library was.", "她问图书馆在哪里。", expected: false)
        assertQuestion("", "", expected: false)
        assertQuestion("   ", "   ", expected: false)
    }

    func testChineseInterrogativeWordsAloneDoNotTrigger() {
        assertQuestion("I don't know why he left.", "我不知道他为什么离开。", expected: false)
        assertQuestion("We discussed how plants make food.", "我们讨论了植物怎么制造食物。", expected: false)
        assertQuestion("This is what she said.", "这就是她说的什么内容。", expected: false)
    }

    func testWhOpenerButRhetoricalKeywordAllowedFalsePositive() {
        // docs/01 §4.3 明确允许的低风险误判
        assertQuestion("What he said was surprising.", "他说的话令人惊讶。", expected: true)
    }

    func testNoPunctuationQuestion() {
        assertQuestion("how do plants make food", expected: true)
    }
}
