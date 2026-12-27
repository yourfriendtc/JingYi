import XCTest
@testable import JingYi

final class XunfeiResultAssemblerTests: XCTestCase {

    private let start = Date(timeIntervalSince1970: 1_700_000_000)

    // MARK: - Helpers

    private func rec(
        _ key: String,
        _ text: String,
        pgs: String? = "apd",
        rg: [Int]? = nil,
        isFinal: Bool = false,
        isLast: Bool = false
    ) -> XunfeiRecognitionFragment {
        XunfeiRecognitionFragment(
            sentenceKey: key,
            text: text,
            pgs: pgs,
            rg: rg,
            isFinal: isFinal,
            isLast: isLast
        )
    }

    private func trans(
        _ key: String,
        _ dst: String,
        isFinal: Bool = false,
        src: String? = nil
    ) -> XunfeiTranslationFragment {
        XunfeiTranslationFragment(sentenceKey: key, src: src, dst: dst, isFinal: isFinal)
    }

    private func run(
        _ steps: [XunfeiSyntheticFixtures.Step],
        startingAt time: Date,
        assembler: inout XunfeiResultAssembler
    ) -> [CaptionSnapshot] {
        var events: [CaptionSnapshot] = []
        var currentTime = time
        for step in steps {
            switch step {
            case .recognition(let fragment):
                events.append(contentsOf: assembler.ingestRecognition(fragment, now: currentTime))
            case .translation(let fragment):
                events.append(contentsOf: assembler.ingestTranslation(fragment, now: currentTime))
            }
            currentTime = currentTime.addingTimeInterval(0.01)
        }
        return events
    }

    // MARK: - Synthetic fixture sequences

    func testSyntheticSentenceOnePartialFinalAndStableID() throws {
        var assembler = XunfeiResultAssembler()
        let events = run(XunfeiSyntheticFixtures.sentenceOne, startingAt: start, assembler: &assembler)

        let finals = events.filter(\.isFinal)
        let partials = events.filter { !$0.isFinal }

        XCTAssertEqual(finals.count, 1)
        let final = try XCTUnwrap(finals.first)
        XCTAssertEqual(final.english, XunfeiSyntheticFixtures.expectedSentenceOneEnglish)
        XCTAssertEqual(final.chinese, XunfeiSyntheticFixtures.expectedSentenceOneChinese)
        XCTAssertFalse(partials.isEmpty)
        for partial in partials {
            XCTAssertEqual(partial.id, final.id, "同一句所有 partial/final 共用 id")
        }
        XCTAssertEqual(events.last, final, "final 应是本句最后一个事件")

        // 流式过程覆盖：apd 增量、rpl 替换（patterns → memories）、译文增长
        XCTAssertTrue(events.contains(where: { $0.english == "The hippocampus" && $0.chinese == "" }))
        XCTAssertTrue(events.contains(where: { $0.english == "The hippocampus replays patterns" }))
        XCTAssertTrue(events.contains(where: {
            $0.english == "The hippocampus replays memories"
                && $0.chinese == "海马体重放记忆"
                && !$0.isFinal
        }))
    }

    func testSyntheticSecondSentenceGetsNewStableID() throws {
        var assembler = XunfeiResultAssembler()
        let firstEvents = run(XunfeiSyntheticFixtures.sentenceOne, startingAt: start, assembler: &assembler)
        let firstFinal = try XCTUnwrap(firstEvents.last(where: \.isFinal))

        let secondEvents = run(
            XunfeiSyntheticFixtures.sentenceTwo,
            startingAt: start.addingTimeInterval(1.0),
            assembler: &assembler
        )
        let secondFinals = secondEvents.filter(\.isFinal)
        XCTAssertEqual(secondFinals.count, 1)
        let secondFinal = try XCTUnwrap(secondFinals.first)
        XCTAssertNotEqual(secondFinal.id, firstFinal.id, "下一句必须换新 id")
        XCTAssertEqual(secondFinal.english, XunfeiSyntheticFixtures.expectedSentenceTwoEnglish)
        XCTAssertEqual(secondFinal.chinese, XunfeiSyntheticFixtures.expectedSentenceTwoChinese)

        for partial in secondEvents.filter({ !$0.isFinal }) {
            XCTAssertEqual(partial.id, secondFinal.id)
            XCTAssertNotEqual(partial.id, firstFinal.id)
        }
        XCTAssertTrue(secondEvents.contains(where: { $0.english == "During slow-wave sleep it strengthens connections" }))
    }

    // MARK: - Sentence identity (sentenceKey)

    func testSameTextDifferentSentenceKeysEachEmitFinal() throws {
        var assembler = XunfeiResultAssembler()
        var events: [CaptionSnapshot] = []

        // s1: "Yes." / "是的"
        events += assembler.ingestRecognition(rec("s1", "Yes."), now: start)
        events += assembler.ingestRecognition(rec("s1", "", isFinal: true), now: start.addingTimeInterval(0.01))
        events += assembler.ingestTranslation(trans("s1", "是的", isFinal: true), now: start.addingTimeInterval(0.02))

        // s2: 完全相同的文本，但句身份不同
        events += assembler.ingestRecognition(rec("s2", "Yes."), now: start.addingTimeInterval(1.0))
        events += assembler.ingestRecognition(rec("s2", "", isFinal: true), now: start.addingTimeInterval(1.01))
        events += assembler.ingestTranslation(trans("s2", "是的", isFinal: true), now: start.addingTimeInterval(1.02))

        let finals = events.filter(\.isFinal)
        XCTAssertEqual(finals.count, 2, "同文本不同句必须各自 final，禁止按文本相同忽略")
        XCTAssertEqual(finals.map(\.english), ["Yes.", "Yes."])
        XCTAssertEqual(finals.map(\.chinese), ["是的", "是的"])
        XCTAssertNotEqual(finals[0].id, finals[1].id)

        let s1Partials = events.filter { !$0.isFinal && $0.id == finals[0].id }
        let s2Partials = events.filter { !$0.isFinal && $0.id == finals[1].id }
        XCTAssertFalse(s1Partials.isEmpty)
        XCTAssertFalse(s2Partials.isEmpty)
        XCTAssertTrue(s1Partials.allSatisfy { $0.isFinal == false })
    }

    func testDuplicateFinalForClosedSentenceKeyIsIgnoredByIdentity() {
        var assembler = XunfeiResultAssembler()
        _ = assembler.ingestRecognition(rec("s1", "Hello"), now: start)
        _ = assembler.ingestRecognition(rec("s1", "", isFinal: true), now: start.addingTimeInterval(0.01))
        let finalEvents = assembler.ingestTranslation(trans("s1", "你好", isFinal: true), now: start.addingTimeInterval(0.02))
        XCTAssertEqual(finalEvents.filter(\.isFinal).count, 1)

        // 同一 key 已关闭：即使文本完全不同也必须忽略（按句身份，而非文本判重）
        XCTAssertEqual(
            assembler.ingestRecognition(rec("s1", "Different text", isFinal: true), now: start.addingTimeInterval(1.0)),
            []
        )
        XCTAssertEqual(
            assembler.ingestTranslation(trans("s1", "不同的译文", isFinal: true), now: start.addingTimeInterval(1.0)),
            []
        )
        XCTAssertNil(assembler.currentID)
        XCTAssertEqual(assembler.tick(now: start.addingTimeInterval(2.0)), [])
        XCTAssertEqual(assembler.finish(), [])
    }

    func testLateTranslationForOldSentenceDoesNotEnterNewSentence() throws {
        var assembler = XunfeiResultAssembler(alignmentWindow: 0.25)
        let t0 = start
        var events: [CaptionSnapshot] = []

        // s1 完整 final
        events += assembler.ingestRecognition(rec("s1", "First sentence."), now: t0)
        events += assembler.ingestRecognition(rec("s1", "", isFinal: true), now: t0.addingTimeInterval(0.01))
        events += assembler.ingestTranslation(trans("s1", "第一句。", isFinal: true), now: t0.addingTimeInterval(0.02))
        XCTAssertEqual(events.filter(\.isFinal).count, 1)
        let firstFinal = try XCTUnwrap(events.first(where: \.isFinal))

        // 新句 s2 开始
        events += assembler.ingestRecognition(rec("s2", "Second sentence"), now: t0.addingTimeInterval(1.0))
        XCTAssertEqual(assembler.currentSentenceKey, "s2")
        XCTAssertEqual(assembler.english, "Second sentence")
        XCTAssertEqual(assembler.chinese, "")
        XCTAssertNotEqual(assembler.currentID, firstFinal.id)

        // s1 的迟到译文（partial + final）不得进入 s2
        XCTAssertEqual(
            assembler.ingestTranslation(trans("s1", "迟到的旧译文", isFinal: false), now: t0.addingTimeInterval(1.01)),
            []
        )
        XCTAssertEqual(
            assembler.ingestTranslation(trans("s1", "迟到的旧译文。", isFinal: true), now: t0.addingTimeInterval(1.02)),
            []
        )
        XCTAssertEqual(assembler.chinese, "")
        XCTAssertEqual(assembler.english, "Second sentence")

        // s2 自己的译文与 final 正常
        let s2TranslationPartial = assembler.ingestTranslation(trans("s2", "第二句"), now: t0.addingTimeInterval(1.1))
        XCTAssertTrue(s2TranslationPartial.allSatisfy { !$0.chinese.contains("旧") })
        events += s2TranslationPartial
        events += assembler.ingestRecognition(rec("s2", "is here."), now: t0.addingTimeInterval(1.2))
        events += assembler.ingestRecognition(rec("s2", "", isFinal: true), now: t0.addingTimeInterval(1.21))
        events += assembler.ingestTranslation(trans("s2", "第二句在这里。", isFinal: true), now: t0.addingTimeInterval(1.22))

        let finals = events.filter(\.isFinal)
        XCTAssertEqual(finals.count, 2)
        let secondFinal = try XCTUnwrap(finals.last)
        XCTAssertEqual(secondFinal.english, "Second sentence is here.")
        XCTAssertEqual(secondFinal.chinese, "第二句在这里。")
        XCTAssertFalse(secondFinal.chinese.contains("旧"))
        XCTAssertNotEqual(secondFinal.id, firstFinal.id)
    }

    func testLateOldTranslationFinalizesOldSentenceWithoutLeakingIntoNewSentence() throws {
        var assembler = XunfeiResultAssembler(alignmentWindow: 0.25)
        let t0 = start

        _ = assembler.ingestRecognition(rec("s1", "First."), now: t0)
        let s1RecognitionFinal = assembler.ingestRecognition(rec("s1", "", isFinal: true), now: t0.addingTimeInterval(0.01))
        XCTAssertTrue(s1RecognitionFinal.allSatisfy { !$0.isFinal }, "仅英文 final 需等待对齐窗口或翻译 final")

        // s1 的译文还没到，s2 识别已开始：s1 进入 draining 等待迟到译文，s2 成为当前句
        let switchEvents = assembler.ingestRecognition(rec("s2", "Second"), now: t0.addingTimeInterval(0.05))
        XCTAssertTrue(switchEvents.allSatisfy { !$0.isFinal })
        XCTAssertTrue(switchEvents.contains(where: { $0.english == "Second" && !$0.isFinal }))
        XCTAssertEqual(switchEvents.filter { $0.english == "First." }.count, 0)
        XCTAssertEqual(assembler.drainingCount, 1)
        XCTAssertEqual(assembler.currentSentenceKey, "s2")
        XCTAssertEqual(assembler.english, "Second")
        XCTAssertEqual(assembler.chinese, "")

        // s1 迟到译文（partial）只更新旧句，不进入 s2、不产生事件
        XCTAssertEqual(
            assembler.ingestTranslation(trans("s1", "迟到的第一句", isFinal: false), now: t0.addingTimeInterval(0.055)),
            []
        )
        XCTAssertEqual(assembler.chinese, "")
        XCTAssertEqual(assembler.english, "Second")

        // s1 迟到译文 final：按句身份归并回旧句并发旧句 final；s2 仍保持干净
        let lateFinalEvents = assembler.ingestTranslation(trans("s1", "迟到的第一句译文。", isFinal: true), now: t0.addingTimeInterval(0.06))
        let s1Final = try XCTUnwrap(lateFinalEvents.first(where: \.isFinal))
        XCTAssertEqual(lateFinalEvents.filter(\.isFinal).count, 1)
        XCTAssertEqual(s1Final.english, "First.")
        XCTAssertEqual(s1Final.chinese, "迟到的第一句译文。")
        XCTAssertEqual(assembler.drainingCount, 0)
        XCTAssertEqual(assembler.currentSentenceKey, "s2")
        XCTAssertEqual(assembler.english, "Second")
        XCTAssertEqual(assembler.chinese, "")

        // s2 正常收尾
        let s2Translation = assembler.ingestTranslation(trans("s2", "第二句。", isFinal: true), now: t0.addingTimeInterval(0.07))
        XCTAssertTrue(s2Translation.allSatisfy { !$0.isFinal && !$0.chinese.contains("第一句") })
        let s2FinalEvents = assembler.ingestRecognition(rec("s2", "", isFinal: true), now: t0.addingTimeInterval(0.08))
        let s2Final = try XCTUnwrap(s2FinalEvents.first(where: \.isFinal))
        XCTAssertEqual(s2Final.english, "Second")
        XCTAssertEqual(s2Final.chinese, "第二句。")
        XCTAssertFalse(s2Final.chinese.contains("第一句"))
        XCTAssertNotEqual(s2Final.id, s1Final.id)
    }

    func testRetiredSentenceFinalizesByAlignmentWindowIfTranslationNeverArrives() throws {
        var assembler = XunfeiResultAssembler(alignmentWindow: 0.25)
        let t0 = start
        _ = assembler.ingestRecognition(rec("s1", "First."), now: t0)
        _ = assembler.ingestRecognition(rec("s1", "", isFinal: true), now: t0.addingTimeInterval(0.01))
        _ = assembler.ingestRecognition(rec("s2", "Second"), now: t0.addingTimeInterval(0.05))
        XCTAssertEqual(assembler.drainingCount, 1)
        XCTAssertEqual(assembler.currentSentenceKey, "s2")

        // s1 的 englishFinalAt = t0+0.01，窗口 0.25 → t0+0.25 尚未到，t0+0.26 到期
        XCTAssertEqual(assembler.tick(now: t0.addingTimeInterval(0.25)), [])
        let drained = assembler.tick(now: t0.addingTimeInterval(0.26))
        XCTAssertEqual(drained.count, 1)
        XCTAssertTrue(drained[0].isFinal)
        XCTAssertEqual(drained[0].english, "First.")
        XCTAssertEqual(drained[0].chinese, "")
        XCTAssertEqual(assembler.drainingCount, 0)
        XCTAssertEqual(assembler.currentSentenceKey, "s2")
        XCTAssertEqual(assembler.english, "Second")
        XCTAssertEqual(assembler.tick(now: t0.addingTimeInterval(1.0)), [])
    }

    func testThreeSentenceFinalOrderFlushesOlderDrainingBeforeCurrentFinal() throws {
        var assembler = XunfeiResultAssembler(alignmentWindow: 0.25)
        let t0 = start
        _ = assembler.ingestRecognition(rec("s1", "One."), now: t0)
        _ = assembler.ingestRecognition(rec("s1", "", isFinal: true), now: t0.addingTimeInterval(0.01))
        _ = assembler.ingestRecognition(rec("s2", "Two."), now: t0.addingTimeInterval(0.05)) // s1 进入 draining
        XCTAssertEqual(assembler.drainingCount, 1)
        let s2Translation = assembler.ingestTranslation(trans("s2", "第二句。", isFinal: true), now: t0.addingTimeInterval(0.06))
        XCTAssertTrue(s2Translation.allSatisfy { !$0.isFinal }, "s2 仅译文 final，英文尚未 final，不应成句")
        XCTAssertEqual(assembler.currentSentenceKey, "s2")

        // s3 开始：retireCurrent(s2) 时 s2 已就绪（chineseFinal=true）→ 必须先 flush 更老的 s1，再发 s2 final，再发 s3 partial。
        let switchEvents = assembler.ingestRecognition(rec("s3", "Three."), now: t0.addingTimeInterval(0.07))
        XCTAssertEqual(switchEvents.count, 3)
        XCTAssertEqual(switchEvents[0].english, "One.")
        XCTAssertTrue(switchEvents[0].isFinal)
        XCTAssertEqual(switchEvents[0].chinese, "")
        XCTAssertEqual(switchEvents[1].english, "Two.")
        XCTAssertTrue(switchEvents[1].isFinal)
        XCTAssertEqual(switchEvents[1].chinese, "第二句。")
        XCTAssertEqual(switchEvents[2].english, "Three.")
        XCTAssertFalse(switchEvents[2].isFinal)
        XCTAssertNotEqual(switchEvents[0].id, switchEvents[1].id)
        XCTAssertEqual(switchEvents[2].id, assembler.currentID)
        XCTAssertEqual(assembler.drainingCount, 0)
        XCTAssertEqual(assembler.currentSentenceKey, "s3")
    }

    func testLateTranslationForMiddleDrainingSentenceFlushesOlderDrainingFirst() {
        var assembler = XunfeiResultAssembler(alignmentWindow: 0.25)
        let t0 = start
        _ = assembler.ingestRecognition(rec("s1", "One."), now: t0)
        _ = assembler.ingestRecognition(rec("s1", "", isFinal: true), now: t0.addingTimeInterval(0.01))
        _ = assembler.ingestRecognition(rec("s2", "Two."), now: t0.addingTimeInterval(0.05)) // s1 draining
        _ = assembler.ingestRecognition(rec("s2", "", isFinal: true), now: t0.addingTimeInterval(0.06))
        _ = assembler.ingestRecognition(rec("s3", "Three."), now: t0.addingTimeInterval(0.07)) // s2 draining
        XCTAssertEqual(assembler.drainingCount, 2)
        XCTAssertEqual(assembler.currentSentenceKey, "s3")

        // s2 的迟到译文到达：必须先 flush 更老的 s1，再发 s2 final；s3 不受影响。
        let events = assembler.ingestTranslation(trans("s2", "第二句。", isFinal: true), now: t0.addingTimeInterval(0.08))
        XCTAssertEqual(events.count, 2)
        XCTAssertEqual(events.map(\.english), ["One.", "Two."])
        XCTAssertEqual(events.map(\.chinese), ["", "第二句。"])
        XCTAssertTrue(events.allSatisfy(\.isFinal))
        XCTAssertEqual(assembler.drainingCount, 0)
        XCTAssertEqual(assembler.currentSentenceKey, "s3")
        XCTAssertEqual(assembler.english, "Three.")
        XCTAssertEqual(assembler.chinese, "")
    }

    func testNewerSentenceFinalFlushesOlderDrainingSentenceFirst() {
        var assembler = XunfeiResultAssembler(alignmentWindow: 0.25)
        let t0 = start
        _ = assembler.ingestRecognition(rec("s1", "First."), now: t0)
        _ = assembler.ingestRecognition(rec("s1", "", isFinal: true), now: t0.addingTimeInterval(0.01))
        _ = assembler.ingestRecognition(rec("s2", "Second."), now: t0.addingTimeInterval(0.05))
        XCTAssertEqual(assembler.drainingCount, 1)
        let s2RecognitionFinal = assembler.ingestRecognition(rec("s2", "", isFinal: true), now: t0.addingTimeInterval(0.06))
        XCTAssertTrue(s2RecognitionFinal.allSatisfy { !$0.isFinal })

        // s2 成句时先 flush 更早的 s1（无译文），再发 s2 final，保持句序
        let events = assembler.ingestTranslation(trans("s2", "第二句。", isFinal: true), now: t0.addingTimeInterval(0.07))
        XCTAssertEqual(events.count, 2)
        XCTAssertTrue(events.allSatisfy(\.isFinal))
        XCTAssertEqual(events.map(\.english), ["First.", "Second."])
        XCTAssertEqual(events.map(\.chinese), ["", "第二句。"])
        XCTAssertEqual(assembler.drainingCount, 0)
        XCTAssertNil(assembler.currentID)
    }

    func testLateRecognitionForClosedSentenceIsIgnored() {
        var assembler = XunfeiResultAssembler()
        _ = assembler.ingestRecognition(rec("s1", "Done."), now: start)

        // ls 关闭识别流：记录英文 final，但同句译文 final 仍可补齐，因此不立刻发 final。
        let afterLast = assembler.ingestRecognition(rec("s1", "", isFinal: true, isLast: true), now: start.addingTimeInterval(0.01))
        XCTAssertTrue(afterLast.allSatisfy { !$0.isFinal })
        XCTAssertEqual(assembler.english, "Done.")

        // ls 之后同句 key 的迟到识别一律忽略：不改文本、不触发任何事件。
        XCTAssertEqual(assembler.ingestRecognition(rec("s1", "Late", isFinal: false), now: start.addingTimeInterval(0.05)), [])
        XCTAssertEqual(assembler.ingestRecognition(rec("s1", "Late final", isFinal: true), now: start.addingTimeInterval(0.06)), [])
        XCTAssertEqual(assembler.english, "Done.")

        // 译文 final 一直不来：对齐窗口到期后按已有内容成句，随后关闭该句 key。
        let finals = assembler.tick(now: start.addingTimeInterval(1.0))
        XCTAssertEqual(finals.filter(\.isFinal).count, 1)
        XCTAssertEqual(finals.first?.english, "Done.")
        XCTAssertNil(assembler.currentID)
        XCTAssertEqual(assembler.ingestRecognition(rec("s1", "Late", isFinal: true), now: start.addingTimeInterval(1.1)), [])
        XCTAssertEqual(assembler.tick(now: start.addingTimeInterval(2.0)), [])

        // 新句 s2 正常开始
        let s2 = assembler.ingestRecognition(rec("s2", "New sentence."), now: start.addingTimeInterval(3.0))
        XCTAssertEqual(s2.count, 1)
        XCTAssertEqual(s2[0].english, "New sentence.")
        XCTAssertEqual(assembler.currentSentenceKey, "s2")
    }

    func testTranslationBeforeRecognitionMergesBySentenceKey() throws {
        var assembler = XunfeiResultAssembler()
        let t0 = start

        let translationPartials = assembler.ingestTranslation(trans("s1", "你好"), now: t0)
        XCTAssertEqual(translationPartials.count, 1)
        XCTAssertEqual(translationPartials[0].chinese, "你好")
        XCTAssertEqual(translationPartials[0].english, "")
        XCTAssertEqual(assembler.currentSentenceKey, "s1")

        let recognitionPartials = assembler.ingestRecognition(rec("s1", "Hello"), now: t0.addingTimeInterval(0.01))
        XCTAssertEqual(recognitionPartials.last?.english, "Hello")
        XCTAssertEqual(recognitionPartials.last?.chinese, "你好")
        XCTAssertEqual(Set((translationPartials + recognitionPartials).map(\.id)).count, 1)

        let translationFinal = assembler.ingestTranslation(trans("s1", "你好。", isFinal: true), now: t0.addingTimeInterval(0.02))
        XCTAssertTrue(translationFinal.allSatisfy { !$0.isFinal }, "英文识别未 final 不得成句")

        let finalEvents = assembler.ingestRecognition(rec("s1", "", isFinal: true), now: t0.addingTimeInterval(0.03))
        let final = try XCTUnwrap(finalEvents.first(where: \.isFinal))
        XCTAssertEqual(finalEvents.filter(\.isFinal).count, 1)
        XCTAssertEqual(final.english, "Hello")
        XCTAssertEqual(final.chinese, "你好。")
        XCTAssertEqual(final.id, translationPartials[0].id)
    }

    // MARK: - Recognition merge rules

    func testRecognitionFullResendSnapshotReplacesCurrent() {
        var assembler = XunfeiResultAssembler()
        var events: [CaptionSnapshot] = []
        events += assembler.ingestRecognition(rec("s1", "Hello", pgs: "apd"), now: start)
        events += assembler.ingestRecognition(rec("s1", "Hello world", pgs: "apd"), now: start.addingTimeInterval(0.01))
        events += assembler.ingestRecognition(rec("s1", "Hello world!", pgs: "apd"), now: start.addingTimeInterval(0.02))

        XCTAssertEqual(events.map(\.english), ["Hello", "Hello world", "Hello world!"])
        XCTAssertFalse(events.contains(where: { $0.english == "Hello Hello world" }))
        XCTAssertEqual(Set(events.map(\.id)).count, 1)
    }

    func testRecognitionIncrementalFragmentsJoinWithSingleSpace() {
        var assembler = XunfeiResultAssembler()
        var events: [CaptionSnapshot] = []
        events += assembler.ingestRecognition(rec("s1", "Hello", pgs: "apd"), now: start)
        events += assembler.ingestRecognition(rec("s1", "world", pgs: "apd"), now: start)
        events += assembler.ingestRecognition(rec("s1", " again", pgs: "apd"), now: start)
        events += assembler.ingestRecognition(rec("s1", "Hello world again", pgs: "apd"), now: start)

        XCTAssertEqual(events.map(\.english), ["Hello", "Hello world", "Hello world again"])
    }

    func testRecognitionStaleShorterSnapshotIsIgnored() {
        var assembler = XunfeiResultAssembler()
        let first = assembler.ingestRecognition(rec("s1", "Hello world", pgs: "apd"), now: start)
        XCTAssertEqual(first.map(\.english), ["Hello world"])
        let stale = assembler.ingestRecognition(rec("s1", "Hello", pgs: "apd"), now: start)
        XCTAssertEqual(stale, [])
        XCTAssertEqual(assembler.english, "Hello world")
    }

    func testRecognitionReplacementWithRG() {
        var assembler = XunfeiResultAssembler()
        _ = assembler.ingestRecognition(rec("s1", "The cot sat on the mat.", pgs: "apd"), now: start)
        let replaced = assembler.ingestRecognition(rec("s1", "cat", pgs: "rpl", rg: [4, 7]), now: start.addingTimeInterval(0.01))
        XCTAssertEqual(replaced.last?.english, "The cat sat on the mat.")
    }

    func testRecognitionReplacementInvalidRangeIsIgnored() {
        var assembler = XunfeiResultAssembler()
        _ = assembler.ingestRecognition(rec("s1", "The cat sat.", pgs: "apd"), now: start)

        XCTAssertEqual(assembler.ingestRecognition(rec("s1", "dog", pgs: "rpl", rg: [50, 60]), now: start), [])
        XCTAssertEqual(assembler.ingestRecognition(rec("s1", "dog", pgs: "rpl", rg: [5, 2]), now: start), [])
        XCTAssertEqual(assembler.ingestRecognition(rec("s1", "dog", pgs: "rpl", rg: nil), now: start), [])
        XCTAssertEqual(assembler.english, "The cat sat.")
    }

    func testInvalidReplacementNeverSetsFinal() throws {
        var assembler = XunfeiResultAssembler(alignmentWindow: 0.25)
        let t0 = start
        _ = assembler.ingestRecognition(rec("s1", "The cat sat on the mat.", pgs: "apd"), now: t0)

        let invalidFragments: [XunfeiRecognitionFragment] = [
            rec("s1", "dog", pgs: "rpl", rg: nil, isFinal: true),
            rec("s1", "dog", pgs: "rpl", rg: [4], isFinal: true),
            rec("s1", "dog", pgs: "rpl", rg: [50, 60], isFinal: true),
            rec("s1", "dog", pgs: "rpl", rg: [7, 4], isFinal: true),
            rec("s1", "dog", pgs: "rpl", rg: [-1, 2], isFinal: true)
        ]
        for (offset, fragment) in invalidFragments.enumerated() {
            XCTAssertEqual(
                assembler.ingestRecognition(fragment, now: t0.addingTimeInterval(0.01 * Double(offset + 1))),
                [],
                "非法 rpl 必须整帧忽略：\(fragment.rg ?? [])"
            )
        }
        XCTAssertEqual(assembler.english, "The cat sat on the mat.")
        XCTAssertEqual(assembler.tick(now: t0.addingTimeInterval(1.0)), [], "非法 rpl 不得设置 final")

        // 即使翻译随后 final，因英文未 final 也不得成句
        let afterTranslationFinal = assembler.ingestTranslation(trans("s1", "猫坐在垫子上。", isFinal: true), now: t0.addingTimeInterval(1.1))
        XCTAssertTrue(afterTranslationFinal.allSatisfy { !$0.isFinal })
        XCTAssertEqual(assembler.tick(now: t0.addingTimeInterval(2.0)), [])

        // 之后合法的识别 final 才成句一次
        let validFinalEvents = assembler.ingestRecognition(rec("s1", "", isFinal: true), now: t0.addingTimeInterval(2.1))
        let final = try XCTUnwrap(validFinalEvents.first(where: \.isFinal))
        XCTAssertEqual(validFinalEvents.filter(\.isFinal).count, 1)
        XCTAssertEqual(final.english, "The cat sat on the mat.")
        XCTAssertEqual(final.chinese, "猫坐在垫子上。")

        // 非法 rpl 作用于未知句 key 时也不得建句/设置 final
        XCTAssertEqual(
            assembler.ingestRecognition(rec("unknown", "x", pgs: "rpl", rg: [5, 10], isFinal: true), now: t0.addingTimeInterval(3.0)),
            []
        )
        XCTAssertNil(assembler.currentID)
    }

    func testRecognitionWhitespaceNormalized() {
        var assembler = XunfeiResultAssembler()
        let events = assembler.ingestRecognition(rec("s1", "  Hello   world \n", pgs: "apd"), now: start)
        XCTAssertEqual(events.last?.english, "Hello world")
    }

    // MARK: - Translation merge rules

    func testTranslationSnapshotUpdatesWithoutConcatenation() {
        var assembler = XunfeiResultAssembler()
        var events: [CaptionSnapshot] = []
        events += assembler.ingestTranslation(trans("s1", "今天"), now: start)
        events += assembler.ingestTranslation(trans("s1", "今天天气很好"), now: start.addingTimeInterval(0.01))
        events += assembler.ingestTranslation(trans("s1", "今天天气很好"), now: start.addingTimeInterval(0.02))
        events += assembler.ingestTranslation(trans("s1", "今天"), now: start.addingTimeInterval(0.03))
        events += assembler.ingestTranslation(trans("s1", "完全不同的译文"), now: start.addingTimeInterval(0.04))

        XCTAssertEqual(events.map(\.chinese), ["今天", "今天天气很好", "完全不同的译文"])
        XCTAssertFalse(events.last?.chinese.contains("今天") ?? true)
    }

    func testTranslationWhitespaceNormalized() {
        var assembler = XunfeiResultAssembler()
        let events = assembler.ingestTranslation(trans("s1", "  你好\n\n世界  "), now: start)
        XCTAssertEqual(events.last?.chinese, "你好 世界")
    }

    func testTranslationEmptyAndDuplicateFramesIgnored() {
        var assembler = XunfeiResultAssembler()
        XCTAssertEqual(assembler.ingestTranslation(trans("s1", "   "), now: start), [])
        XCTAssertEqual(assembler.ingestTranslation(trans("s1", "", isFinal: true), now: start), [])

        let first = assembler.ingestTranslation(trans("s1", "你好"), now: start)
        XCTAssertEqual(first.map(\.chinese), ["你好"])
        XCTAssertEqual(assembler.ingestTranslation(trans("s1", "你好"), now: start), [])
    }

    // MARK: - Final alignment

    func testRecognitionFinalWaitsForTranslationFinal() {
        var assembler = XunfeiResultAssembler(alignmentWindow: 0.25)
        var events: [CaptionSnapshot] = []
        events += assembler.ingestRecognition(rec("s1", "Hello", pgs: "apd"), now: start)
        events += assembler.ingestRecognition(rec("s1", "", isFinal: true), now: start.addingTimeInterval(0.1))
        XCTAssertTrue(events.allSatisfy { !$0.isFinal })

        events += assembler.ingestTranslation(trans("s1", "你好"), now: start.addingTimeInterval(0.2))
        XCTAssertEqual(assembler.tick(now: start.addingTimeInterval(0.3)), [])
        XCTAssertTrue(events.allSatisfy { !$0.isFinal })

        let finalEvents = assembler.ingestTranslation(trans("s1", "你好。", isFinal: true), now: start.addingTimeInterval(0.36))
        XCTAssertEqual(finalEvents.count, 1)
        let final = finalEvents[0]
        XCTAssertTrue(final.isFinal)
        XCTAssertEqual(final.english, "Hello")
        XCTAssertEqual(final.chinese, "你好。")
        let id = final.id
        for partial in events {
            XCTAssertEqual(partial.id, id)
        }
    }

    func testTranslationFinalFirstNeverEmitsFinalBeforeEnglishFinal() {
        var assembler = XunfeiResultAssembler(alignmentWindow: 0.25)
        let t0 = start
        let partials1 = assembler.ingestTranslation(trans("s1", "你好"), now: t0)
        XCTAssertEqual(partials1.count, 1)
        let partials2 = assembler.ingestTranslation(trans("s1", "你好。", isFinal: true), now: t0.addingTimeInterval(0.01))
        XCTAssertTrue(partials2.allSatisfy { !$0.isFinal })
        XCTAssertEqual(assembler.tick(now: t0.addingTimeInterval(10)), [], "识别未 final 不得强制成 final")

        let recPartial = assembler.ingestRecognition(rec("s1", "Hello"), now: t0.addingTimeInterval(11))
        XCTAssertTrue(recPartial.allSatisfy { !$0.isFinal })

        let finalEvents = assembler.ingestRecognition(rec("s1", "", isFinal: true), now: t0.addingTimeInterval(11.01))
        XCTAssertEqual(finalEvents.count, 1)
        XCTAssertTrue(finalEvents[0].isFinal)
        XCTAssertEqual(finalEvents[0].english, "Hello")
        XCTAssertEqual(finalEvents[0].chinese, "你好。")
    }

    func testAlignmentTimeoutFinalizesWithAvailableTranslation() {
        var assembler = XunfeiResultAssembler(alignmentWindow: 0.25)
        let t0 = start
        let partials = assembler.ingestRecognition(rec("s1", "Complete sentence.", isFinal: true), now: t0)
        XCTAssertEqual(partials.count, 1)
        XCTAssertFalse(partials[0].isFinal)

        _ = assembler.ingestTranslation(trans("s1", "完整句子。", isFinal: false), now: t0.addingTimeInterval(0.1))

        XCTAssertEqual(assembler.tick(now: t0.addingTimeInterval(0.24)), [])
        let forced = assembler.tick(now: t0.addingTimeInterval(0.25))
        XCTAssertEqual(forced.count, 1)
        XCTAssertTrue(forced[0].isFinal)
        XCTAssertEqual(forced[0].english, "Complete sentence.")
        XCTAssertEqual(forced[0].chinese, "完整句子。")
        XCTAssertEqual(assembler.tick(now: t0.addingTimeInterval(1.0)), [])
    }

    func testAlignmentTimeoutWithNoTranslationFinalizesEnglishOnly() {
        var assembler = XunfeiResultAssembler(alignmentWindow: 0.25)
        _ = assembler.ingestRecognition(rec("s1", "No translation yet.", isFinal: true), now: start)
        let forced = assembler.tick(now: start.addingTimeInterval(0.26))
        XCTAssertEqual(forced.count, 1)
        XCTAssertTrue(forced[0].isFinal)
        XCTAssertEqual(forced[0].english, "No translation yet.")
        XCTAssertEqual(forced[0].chinese, "")
    }

    // MARK: - Duplicate / finish / isLast / reset

    func testRepeatedFinalFramesDoNotDuplicateFinal() {
        var assembler = XunfeiResultAssembler()
        var events: [CaptionSnapshot] = []
        events += assembler.ingestRecognition(rec("s1", "Hi", pgs: "apd"), now: start)
        events += assembler.ingestRecognition(rec("s1", "", pgs: "apd", isFinal: true), now: start)
        events += assembler.ingestTranslation(trans("s1", "你好", isFinal: true), now: start.addingTimeInterval(0.01))
        XCTAssertEqual(events.filter(\.isFinal).count, 1)
        let finalID = events.first(where: \.isFinal)?.id

        // 重复发送的上一句 final（识别/翻译，同句 key）都应被按句身份忽略
        XCTAssertEqual(
            assembler.ingestRecognition(rec("s1", "Hi", pgs: "apd", isFinal: true), now: start.addingTimeInterval(1)),
            []
        )
        XCTAssertEqual(
            assembler.ingestEmptyFinal(sentenceKey: "s1", now: start.addingTimeInterval(1)),
            []
        )
        XCTAssertEqual(
            assembler.ingestTranslation(trans("s1", "你好", isFinal: true), now: start.addingTimeInterval(1)),
            []
        )
        XCTAssertEqual(assembler.tick(now: start.addingTimeInterval(2)), [])
        XCTAssertEqual(assembler.finish(), [])
        XCTAssertEqual(events.filter(\.isFinal).count, 1)
        XCTAssertEqual(events.first(where: \.isFinal)?.id, finalID)
    }

    func testUnchangedPartialIsNotRepeated() {
        var assembler = XunfeiResultAssembler()
        let firstRec = assembler.ingestRecognition(rec("s1", "Same", pgs: "apd"), now: start)
        XCTAssertEqual(firstRec.count, 1)
        XCTAssertEqual(assembler.ingestRecognition(rec("s1", "Same", pgs: "apd"), now: start), [])

        let firstTranslation = assembler.ingestTranslation(trans("s1", "相同"), now: start)
        XCTAssertEqual(firstTranslation.count, 1)
        XCTAssertEqual(assembler.ingestTranslation(trans("s1", "相同"), now: start), [])
    }

    func testFinishFlushesPendingSentenceAsFinalOnce() {
        var assembler = XunfeiResultAssembler()
        _ = assembler.ingestRecognition(rec("s1", "English", pgs: "apd"), now: start)
        _ = assembler.ingestTranslation(trans("s1", "中文"), now: start)

        let finalEvents = assembler.finish()
        XCTAssertEqual(finalEvents.count, 1)
        XCTAssertTrue(finalEvents[0].isFinal)
        XCTAssertEqual(finalEvents[0].english, "English")
        XCTAssertEqual(finalEvents[0].chinese, "中文")
        XCTAssertEqual(assembler.finish(), [])
    }

    func testFinishWithoutContentEmitsNothing() {
        var assembler = XunfeiResultAssembler()
        XCTAssertEqual(assembler.finish(), [])
    }

    func testIsLastEmitsSingleFinalWithoutExtraPartial() {
        var assembler = XunfeiResultAssembler()
        let partial = assembler.ingestRecognition(rec("s1", "Done.", pgs: "apd"), now: start)
        XCTAssertEqual(partial.count, 1)
        XCTAssertFalse(partial[0].isFinal)

        // ls 不立刻抢发 final，也不额外发 partial：等待同句译文 final、对齐窗口或 finish()。
        let afterLast = assembler.ingestRecognition(
            rec("s1", "Done.", pgs: "apd", isFinal: true, isLast: true),
            now: start.addingTimeInterval(0.01)
        )
        XCTAssertTrue(afterLast.isEmpty)

        // 同帧稍后到达的译文 final 补齐中文后只发一次 final。
        let finalEvents = assembler.ingestTranslation(
            trans("s1", "完成。", isFinal: true),
            now: start.addingTimeInterval(0.02)
        )
        XCTAssertEqual(finalEvents.count, 1)
        XCTAssertTrue(finalEvents[0].isFinal)
        XCTAssertEqual(finalEvents[0].english, "Done.")
        XCTAssertEqual(finalEvents[0].chinese, "完成。")
        XCTAssertEqual(assembler.finish(), [])
    }

    func testIsLastWithoutTranslationFinalFinalizesOnFinish() {
        var assembler = XunfeiResultAssembler()
        _ = assembler.ingestRecognition(rec("s1", "Done.", pgs: "apd"), now: start)
        let afterLast = assembler.ingestRecognition(
            rec("s1", "Done.", pgs: "apd", isFinal: true, isLast: true),
            now: start.addingTimeInterval(0.01)
        )
        XCTAssertTrue(afterLast.isEmpty)

        let finalEvents = assembler.finish()
        XCTAssertEqual(finalEvents.count, 1)
        XCTAssertTrue(finalEvents[0].isFinal)
        XCTAssertEqual(finalEvents[0].english, "Done.")
        XCTAssertEqual(assembler.finish(), [])
    }

    func testResetClearsInProgressSentence() {
        var assembler = XunfeiResultAssembler()
        _ = assembler.ingestRecognition(rec("s1", "Partial", pgs: "apd"), now: start)
        assembler.reset()
        XCTAssertEqual(assembler.english, "")
        XCTAssertEqual(assembler.chinese, "")
        XCTAssertNil(assembler.currentID)
        XCTAssertEqual(assembler.finish(), [])

        // reset 后同句 key 可重新使用
        let fresh = assembler.ingestRecognition(rec("s1", "Fresh", pgs: "apd"), now: start)
        XCTAssertEqual(fresh.count, 1)
        XCTAssertEqual(fresh[0].english, "Fresh")
    }
}

private extension XunfeiResultAssembler {
    /// 重复的「空 final」帧（供应商可能重发）不应产生任何事件。
    mutating func ingestEmptyFinal(sentenceKey: String, now: Date) -> [CaptionSnapshot] {
        ingestRecognition(
            XunfeiRecognitionFragment(sentenceKey: sentenceKey, text: "", pgs: "apd", isFinal: true),
            now: now
        )
    }
}
