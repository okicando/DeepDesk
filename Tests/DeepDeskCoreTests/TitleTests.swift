import XCTest
@testable import DeepDeskCore

final class TitleTests: XCTestCase {
    private func title(_ question: String) -> String {
        Conversation(id: UUID(), question: question).title
    }

    private func legacy(_ question: String) -> Conversation {
        var chat = Conversation(id: UUID(), question: question)
        chat.title = String(question.prefix(38).prefix(while: { !$0.isNewline }))
        chat.turns = [Turn(question: question, model: "test", thinking: false)]
        return chat
    }

    func testMaterialHeadingsIgnoreBracketsAndPDFPageLabels() {
        XCTAssertEqual(title("【材料】\n【第 1 页】\n\n星河科技采购协议\n第一条"), "星河科技采购协议")
        XCTAssertEqual(title("[材料]\r\n [第 1 页] \r\n---\r\n## **风险清单**\r\n其余内容"), "风险清单")
        XCTAssertEqual(title("【第 1 页】\n第 1 页 共 3 页\n2025 年财务报表"), "2025 年财务报表")
        XCTAssertEqual(title("【材料】\n【第 1 页】\n— 1 —\n1 / 16\n星海年度报告"), "星海年度报告")
        XCTAssertEqual(title("【材料】\n【第 1 页】\n【材料】\n【第 2 页】\n末页摘要"), "末页摘要")
        XCTAssertEqual(title("【材料】\n【第 1 页】"), "导入材料")
    }

    func testSharedTemplatesAndCustomRequestsDistinguishDifferentMaterials() {
        for template in OfficeTemplate.allCases {
            let prompt = template.prompt
            XCTAssertEqual(title(prompt + "【材料】\n摘要甲"), "摘要甲")
            XCTAssertEqual(title(prompt + "摘要乙"), "摘要乙")
            XCTAssertEqual(title(prompt), template.rawValue)
            XCTAssertEqual(title(prompt + "我方是甲方\n\n【材料】\n摘要丙"), "摘要丙")
        }
        XCTAssertEqual(title("请分析\n\n【材料】\n星海半年报"), "星海半年报")
        XCTAssertEqual(title("请分析\n\n【材料】"), "请分析")
    }

    func testTitleIgnoresLocalPathAndRespectsCharacterLimit() {
        let text = String(repeating: "🏢甲", count: 25)
        XCTAssertEqual(title("【材料】\n/Users/example/file.pdf\nfile:///tmp/example.pdf\nC:\\data\\demo.pdf\n" + text),
                       String(text.prefix(38)))
    }

    func testPreservesOrdinaryPromptsIncludingLiteralMarkers() {
        for prompt in ["复核金额\n已收款 10 元", "解释[材料]一词", "# 讨论\n这次标题保留符号", "第 1 页有什么？", "第 1 页"] {
            XCTAssertEqual(title(prompt), String(prompt.prefix(while: { !$0.isNewline })))
        }
        let userQuestion = OfficeTemplate.report.prompt.prefix(38) + "具体指什么？\n其他内容"
        XCTAssertEqual(title(String(userQuestion)), String(userQuestion.prefix(38)))
    }

    func testRepairsOnlyLegacyPlaceholdersWithoutAffectingOtherFields() throws {
        for prefix in ["[材料]\n", "【材料】\n", "【第 1 页】\n", OfficeTemplate.contract.prompt] {
            let old = legacy(prefix + "独立项目核对表")
            let encoded = try JSONEncoder().encode(old)
            var chat = try JSONDecoder().decode(Conversation.self, from: encoded)
            XCTAssertTrue(chat.repairLegacyTitle())
            XCTAssertEqual(chat.title, "独立项目核对表")
            XCTAssertFalse(chat.repairLegacyTitle())
            XCTAssertEqual(chat.id, old.id)
            XCTAssertEqual(chat.turns, old.turns)
            XCTAssertEqual(chat.updatedAt, old.updatedAt)
        }
    }

    func testPreservesRenamedAndExistingOrdinaryTitles() {
        var chat = legacy("【材料】\n合同正文")
        chat.title = "我自己起的标题"
        XCTAssertFalse(chat.repairLegacyTitle())
        XCTAssertEqual(chat.title, "我自己起的标题")
        var question = legacy("请核对材料\n【材料】\n合同正文")
        XCTAssertFalse(question.repairLegacyTitle())
        question.title = "【材料】"
        XCTAssertFalse(question.repairLegacyTitle())
        XCTAssertEqual(question.title, "【材料】")
        XCTAssertEqual(question.turns[0].question, "请核对材料\n【材料】\n合同正文")
    }
}
