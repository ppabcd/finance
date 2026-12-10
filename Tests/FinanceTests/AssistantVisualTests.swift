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

    func testTonesColourGoodAndBadNews() throws {
        XCTAssertEqual(TableVisual.tone(of: "+Rp1.000"), .positive)
        XCTAssertEqual(TableVisual.tone(of: "-$12.50"), .negative)
        XCTAssertEqual(TableVisual.tone(of: "(1,250)"), .negative)
        XCTAssertNil(TableVisual.tone(of: "Rp1.000"))
        XCTAssertNil(TableVisual.tone(of: "Food"))
        let figures = try DisplayTools.visual(named: "show_figures", from: [
            "title": "t", "figures": [["label": "Out", "value": "Rp1", "tone": "negative"], ["label": "In", "value": "Rp2", "tone": "odd"]],
        ])
        guard case .stats(let stats) = figures else { return XCTFail("no figures") }
        XCTAssertEqual(stats.figures.map(\.tone), [.negative, nil])
        let chart = AssistantVisual.chart(try ChartVisual(title: "c", kind: .bar, points: [.init(label: "a", value: 1)], unit: "IDR"))
        XCTAssertEqual(VisualDetail.table(of: chart)?.columns, ["Label", "IDR"])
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
        XCTAssertEqual(ChartVisualView.compact(4_000_000, locale: Locale(identifier: "id_ID")).filter { !$0.isWhitespace }, "4jt")
        XCTAssertEqual(ChartVisualView.compact(4_000_000, locale: Locale(identifier: "en_US")), "4M")
        XCTAssertEqual(try TableVisual(title: "", columns: ["a", "b"], rows: [["x, y", "1"]]).csv, "a,b\n\"x, y\",1")
    }

    func testAmountsFromOtherRegionsReadTheSame() {
        let cases: [(String, Double)] = [
            ("$1,250.50", 1250.5), ("€1.234,56", 1234.56), ("1 234,56 €", 1234.56), ("1\u{202F}234,56\u{00A0}€", 1234.56),
            ("CHF 1'234.50", 1234.5), ("¥1,000", 1000), ("-$12.50", -12.5), ("(1,250)", -1250), ("₹1,25,000", 125_000),
            ("USD 3", 3), ("12.5%", 12.5),
        ]
        for (text, expected) in cases { XCTAssertEqual(VisualNumber.value(of: text), expected, text) }
        XCTAssertNil(VisualNumber.value(of: "N/A"))
        XCTAssertNil(VisualNumber.value(of: "3 Des"))
        XCTAssertNil(VisualNumber.value(of: "Dec 3"))
        XCTAssertNil(VisualNumber.value(of: "2026-12-10"))
    }

    func testMoneyFollowsTheOwnersRegion() {
        let rupiah = Money(amount: 1_250_000, currency: "IDR")
        XCTAssertTrue(MoneyText.formatted(rupiah, locale: Locale(identifier: "en_US")).contains("1,250,000"))
        XCTAssertTrue(MoneyText.formatted(rupiah, locale: Locale(identifier: "id_ID")).contains("1.250.000"))
        XCTAssertTrue(MoneyText.formatted(Money(amount: 12.5, currency: "EUR"), locale: Locale(identifier: "de_DE")).contains("12,50"))
        XCTAssertTrue(AssistantInstructions.conversation(categories: [], locale: Locale(identifier: "en_US")).contains("1,250,000"))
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

    func testAssistantFilesFromBeforeReportVisualsStillOpen() throws {
        let minimal = try JSONDecoder().decode(AssistantContents.self, from: Data(#"{"reports":{"2026-11":"ok"}}"#.utf8))
        XCTAssertEqual(minimal.reports["2026-11"], "ok")
        XCTAssertTrue(minimal.reportVisuals.isEmpty)
        var saved = AssistantContents()
        saved.reportVisuals["2026-12"] = [.stats(try StatsVisual(title: "t", figures: [.init(label: "a", value: "1")]))]
        let reopened = try JSONDecoder().decode(AssistantContents.self, from: JSONEncoder().encode(saved))
        XCTAssertEqual(reopened, saved)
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
