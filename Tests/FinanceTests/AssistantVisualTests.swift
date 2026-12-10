import XCTest
@testable import Finance

@MainActor
final class AssistantVisualTests: XCTestCase {
    func testATableToolCallIsDrawnAndItsRowsLineUp() async throws {
        var shown: [AssistantVisual] = []
        let tools = DisplayTools { shown.append($0) }
        let table = try XCTUnwrap(tools.definitions.first { $0.name == "show_table" })
        let result = await tools.call(table, arguments: [
            "title": "Top", "columns": ["Category", "Amount"], "rows": [["Food", "Rp1.250.000"], ["Fees", 2500, "extra"], ["Gift"]],
        ])
        XCTAssertFalse(result.isError)
        guard case .table(let drawn)? = shown.first else { return XCTFail("no table") }
        XCTAssertEqual(drawn.rows, [["Food", "Rp1.250.000"], ["Fees", "2500"], ["Gift", ""]])
        XCTAssertTrue(drawn.isNumeric(column: 1), "amounts are numbers; Gift's empty cell doesn't count")
        XCTAssertFalse(drawn.isNumeric(column: 0))
        XCTAssertTrue(tools.definitions.allSatisfy(\.isReadOnly))
    }

    func testChartsNeedAKindAndNumbers() throws {
        let chart = try DisplayTools.visual(named: "show_chart", from: [
            "title": "By month", "kind": "line", "points": [["label": "Jan", "value": 10], ["label": "Feb", "value": "Rp2.000"], ["label": "x"]],
        ])
        guard case .chart(let drawn) = chart else { return XCTFail("no chart") }
        XCTAssertEqual(drawn.points.map(\.value), [10, 2000])
        XCTAssertThrowsError(try DisplayTools.visual(named: "show_chart", from: ["title": "t", "kind": "pie", "points": []]))
        XCTAssertThrowsError(try DisplayTools.visual(named: "show_figures", from: ["title": "t", "figures": []]))
    }

    func testNumbersInEitherNotation() {
        XCTAssertEqual(VisualNumber.value(of: "Rp1.250.000"), 1_250_000)
        XCTAssertEqual(VisualNumber.value(of: "1,250,000.50"), 1_250_000.5)
        XCTAssertEqual(VisualNumber.value(of: "12,5%"), 12.5)
        XCTAssertEqual(VisualNumber.value(of: "−2.500"), -2500)
        XCTAssertNil(VisualNumber.value(of: "Food"))
        XCTAssertEqual(ChartVisualView.compact(4_000_000).filter { !$0.isWhitespace }, "4jt")
        XCTAssertEqual(try TableVisual(title: "", columns: ["a", "b"], rows: [["x, y", "1"]]).csv, "a,b\n\"x, y\",1")
    }

    func testMarkdownRepliesBecomeBlocksAndTables() {
        let reply = "## Ringkasan\nPengeluaran naik.\nTerutama makan.\n- Makan\n2. Transport\n\n| Kategori | Jumlah |\n|---|---:|\n| Makan | Rp100 |\n---"
        XCTAssertEqual(MarkdownBlock.blocks(in: reply).count, 5)
        XCTAssertEqual(MarkdownBlock.blocks(in: reply).first, .heading("Ringkasan"))
        XCTAssertEqual(MarkdownBlock.blocks(in: reply)[1], .paragraph("Pengeluaran naik.\nTerutama makan."))
        guard case .table(let table) = MarkdownBlock.blocks(in: reply)[4] else { return XCTFail("no table") }
        XCTAssertEqual(table.columns, ["Kategori", "Jumlah"])
        XCTAssertEqual(table.rows, [["Makan", "Rp100"]])
    }

    func testOlderConversationsStillOpenAndVisualsStayOutOfHistory() throws {
        let old = #"[{"id":"\#(UUID().uuidString)","role":"assistant","text":"hi","date":0}]"#
        let entries = try JSONDecoder().decode([ChatEntry].self, from: Data(old.utf8))
        XCTAssertNil(entries.first?.visual)
        let visual = AssistantVisual.stats(try StatsVisual(title: "t", figures: [.init(label: "a", value: "1")]))
        let conversation = entries + [ChatEntry(role: .visual, text: "t", visual: visual)]
        XCTAssertEqual(ConversationTurn.turns(from: conversation, last: 4).count, 1)
    }
}
