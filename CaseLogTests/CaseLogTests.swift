import SwiftData
import XCTest
@testable import CaseLog

@MainActor
final class CaseLogTests: XCTestCase {
    private var container: ModelContainer!

    override func setUp() async throws {
        container = try ModelContainer(
            for: SecureStore.schema,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }

    /// Model objects are inserted into an in-memory store, as they would be in the app.
    private func insert(_ caseItem: SurgicalCase) -> SurgicalCase {
        container.mainContext.insert(caseItem)
        return caseItem
    }

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        DischargeWeek.calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    func testAgeIsWholeYearsOnSurgeryDay() {
        XCTAssertEqual(SurgicalCase.age(birth: date(1960, 10, 28), on: date(2026, 10, 27)), 65)
        XCTAssertEqual(SurgicalCase.age(birth: date(1960, 10, 28), on: date(2026, 10, 28)), 66)
    }

    func testWeekRunsMondayToSunday() {
        let week = DischargeWeek.interval(containing: date(2026, 10, 28)) // a Wednesday
        let calendar = DischargeWeek.calendar
        XCTAssertEqual(calendar.component(.weekday, from: week.start), 2) // Monday
        XCTAssertEqual(calendar.component(.day, from: week.start), 26)
        XCTAssertEqual(calendar.component(.day, from: week.end), 2) // next Monday, Nov 2
    }

    func testWeekIncludesOnlyDischargedCasesInRange() {
        let inWeek = insert(SurgicalCase(firstName: "A", lastName: "Inweek", surgeryDate: date(2026, 10, 20)))
        inWeek.dischargeDate = date(2026, 11, 1)
        let nextWeek = insert(SurgicalCase(firstName: "B", lastName: "Nextweek", surgeryDate: date(2026, 10, 25)))
        nextWeek.dischargeDate = date(2026, 11, 2)
        let stillInHospital = insert(SurgicalCase(firstName: "C", lastName: "Inpatient", surgeryDate: date(2026, 10, 27)))
        let deleted = insert(SurgicalCase(firstName: "D", lastName: "Deleted", surgeryDate: date(2026, 10, 20)))
        deleted.dischargeDate = date(2026, 10, 27)
        deleted.deletedAt = .now

        let week = DischargeWeek.interval(containing: date(2026, 10, 28))
        let result = DischargeWeek.cases([inWeek, nextWeek, stillInHospital, deleted], in: week)
        XCTAssertEqual(result.map(\.lastName), ["Inweek"])
    }

    func testPDFRowsMatchColumns() {
        let caseItem = insert(SurgicalCase(
            firstName: "Jane",
            lastName: "Doe",
            dateOfBirth: date(1958, 3, 14),
            gender: .female,
            surgeryDate: date(2026, 1, 12),
            referringProvider: "Dr. Example",
            procedures: ["AV replacement", "CABG"]
        ))
        caseItem.dischargeDate = date(2026, 1, 16)
        caseItem.dischargeDestination = .home
        caseItem.dischargeNotes = "Sample discharge note"

        let rows = DischargeListPDF.rows(for: [caseItem])
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0].count, DischargeListPDF.columns.count)
        XCTAssertEqual(rows[0][0], "Doe, Jane")
        XCTAssertEqual(rows[0][1], "03/14/1958")
        XCTAssertEqual(rows[0][2], "67")
        XCTAssertEqual(rows[0][6], "Home")
        XCTAssertEqual(rows[0][8], "AV replacement\nCABG")
        XCTAssertEqual(rows[0][9], "None")
    }

    func testPDFRendersAndColumnsFitPage() {
        XCTAssertEqual(DischargeListPDF.columns.reduce(0) { $0 + $1.width }, 720)
        let week = DischargeWeek.interval(containing: date(2026, 10, 28))
        let data = DischargeListPDF.render(cases: [], week: week)
        XCTAssertEqual(String(decoding: data.prefix(4), as: UTF8.self), "%PDF")
    }

    // MARK: Excel export

    func testZipChecksumAndColumnLetters() {
        XCTAssertEqual(CRC32.checksum(Data("123456789".utf8)), 0xCBF4_3926)
        XCTAssertEqual(XLSXWorkbook.columnLetter(0), "A")
        XCTAssertEqual(XLSXWorkbook.columnLetter(25), "Z")
        XCTAssertEqual(XLSXWorkbook.columnLetter(26), "AA")
        XCTAssertEqual(XLSXWorkbook.columnLetter(41), "AP")
    }

    func testExcelDateSerial() {
        // Excel shows 45636 as 12/10/2024.
        XCTAssertEqual(XLSXWorkbook.excelSerial(for: date(2024, 12, 10), calendar: DischargeWeek.calendar), 45636)
    }

    func testTristarColumnsMatchSpreadsheet() {
        let header = DischargeListXLSX.tristarHeader
        XCTAssertEqual(header.count, 42)
        XCTAssertEqual(header.first, "First Name")
        XCTAssertEqual(header[9], "Procedure 1")
        XCTAssertEqual(header[16], "Postoperative Event #1")
        XCTAssertEqual(header[17], "Subcategory Event #1")
        XCTAssertEqual(header.last, "Notes 8")
    }

    func testSlotsJoinOverflowIntoLastSlot() {
        XCTAssertEqual(DischargeListXLSX.slots(["A"], count: 3), ["A", "", ""])
        XCTAssertEqual(DischargeListXLSX.slots(["A", "B", "C", "D"], count: 3), ["A", "B", "C; D"])
    }

    func testExcelRows() {
        let caseItem = insert(SurgicalCase(
            firstName: "Jane",
            lastName: "Doe",
            dateOfBirth: date(1958, 3, 14),
            gender: .female,
            surgeryDate: date(2026, 1, 12),
            referringProvider: "Dr. Example",
            procedures: ["AV replacement", "CABG"]
        ))
        caseItem.dischargeDate = date(2026, 1, 16)
        caseItem.dischargeDestination = .snf
        caseItem.dischargeNotes = "Sample discharge note"
        caseItem.events.append(PostOpEvent(category: "Pulmonary", subcategory: "Prolonged ventilation", dateNoted: date(2026, 1, 13), note: "Extubated POD 2"))

        let list = DischargeListXLSX.listRow(for: caseItem, banded: false)
        XCTAssertEqual(list.count, DischargeListXLSX.listColumns.count)
        XCTAssertEqual(DischargeListXLSX.lengthOfStay(caseItem), 4)
        XCTAssertEqual(DischargeListXLSX.complicationsText(for: caseItem), "Pulmonary: Prolonged ventilation (01/13), Extubated POD 2")
        XCTAssertEqual(list[10].style.fill, .attention) // SNF is highlighted
        XCTAssertEqual(list[12].style.fill, .alert)     // complications are highlighted

        let tristar = DischargeListXLSX.tristarRow(for: caseItem)
        XCTAssertEqual(tristar.count, DischargeListXLSX.tristarHeader.count)
        guard case .text(let event) = tristar[16].value, case .text(let subcategory) = tristar[17].value,
              case .text(let note1) = tristar[34].value, case .text(let note2) = tristar[35].value else {
            return XCTFail("Expected text cells")
        }
        XCTAssertEqual(event, "Pulmonary")
        XCTAssertEqual(subcategory, "Prolonged ventilation")
        XCTAssertEqual(note1, "Sample discharge note")
        XCTAssertEqual(note2, "Pulmonary: Prolonged ventilation (01/13): Extubated POD 2")
    }

    func testExcelFileIsAZipWithBothSheets() {
        let caseItem = insert(SurgicalCase(firstName: "Jane", lastName: "Doe & Co", surgeryDate: date(2026, 1, 12)))
        caseItem.dischargeDate = date(2026, 1, 16)
        let week = DischargeWeek.interval(containing: date(2026, 1, 16))
        let data = DischargeListXLSX.render(cases: [caseItem], week: week)

        XCTAssertEqual(Array(data.prefix(4)), [0x50, 0x4B, 0x03, 0x04])
        // Entries are stored uncompressed, so the XML can be searched directly.
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(text.contains("xl/worksheets/sheet1.xml"))
        XCTAssertTrue(text.contains("xl/worksheets/sheet2.xml"))
        XCTAssertTrue(text.contains("<sheet name=\"Discharge list\""))
        XCTAssertTrue(text.contains("<sheet name=\"Tristar format\""))
        XCTAssertTrue(text.contains("Doe &amp; Co"))
        XCTAssertFalse(text.contains("vbaProject"))
        // The document title holds no PHI.
        XCTAssertTrue(text.contains("<dc:title>Discharge list</dc:title>"))
    }
}
