import Foundation

/// The weekly discharge list as an Excel workbook with two tabs:
/// - "Discharge list": one readable row per patient for the office nurses, with complications
///   in red, SNF and Rehab discharges in amber, and two columns for the office to fill in.
/// - "Tristar format": the 42 columns of the Discharge List sheet in
///   "Patient discharge list - Tristar CV Surgery", so rows paste straight into that workbook.
enum DischargeListXLSX {
    static let followUpOptions = ["Yes", "No", "Pending"]

    // MARK: Discharge list tab

    static let listColumns: [XLSXSheet.Column] = [
        .init(title: "Last name", width: 14),
        .init(title: "First name", width: 12),
        .init(title: "DOB", width: 11, align: .center),
        .init(title: "Age", width: 6, align: .center),
        .init(title: "Sex", width: 8),
        .init(title: "Surgeon", width: 11),
        .init(title: "Procedures", width: 22),
        .init(title: "OR date", width: 11, align: .center),
        .init(title: "DC date", width: 11, align: .center),
        .init(title: "LOS (days)", width: 7, align: .center),
        .init(title: "Disposition", width: 11),
        .init(title: "Referring provider", width: 17),
        .init(title: "Complications", width: 32),
        .init(title: "Discharge notes", width: 28),
        .init(title: "Follow-up booked", width: 11),
        .init(title: "Office notes", width: 26),
    ]

    /// Column index of "Follow-up booked", which gets the Yes / No / Pending dropdown.
    static let followUpColumn = 14

    /// "Pulmonary: Prolonged ventilation (10/27), note", one line per event.
    static func complicationsText(for caseItem: SurgicalCase) -> String {
        let lines = caseItem.sortedEvents.map { event -> String in
            var line = "\(event.summary) (\(shortDate(event.dateNoted)))"
            if !event.note.isEmpty {
                line += ", \(event.note)"
            }
            return line
        }
        return lines.joined(separator: "\n")
    }

    static func lengthOfStay(_ caseItem: SurgicalCase, calendar: Calendar = DischargeWeek.calendar) -> Int? {
        guard let discharge = caseItem.dischargeDate else { return nil }
        let start = calendar.startOfDay(for: caseItem.surgeryDate)
        let end = calendar.startOfDay(for: discharge)
        return calendar.dateComponents([.day], from: start, to: end).day
    }

    static func listRow(for caseItem: SurgicalCase, banded: Bool) -> [XLSXCell] {
        let base: XLSXStyle.Fill = banded ? .band : .none
        let text = XLSXStyle(fill: base, ruled: true)
        let centeredNumber = XLSXStyle(fill: base, align: .center, format: .integer, ruled: true)
        let centeredDate = XLSXStyle(fill: base, align: .center, format: .date, ruled: true)

        let complications = complicationsText(for: caseItem)
        let complicationsCell: XLSXCell = complications.isEmpty
            ? .text("None", XLSXStyle(font: .muted, fill: base, ruled: true))
            : .text(complications, XLSXStyle(font: .alert, fill: .alert, ruled: true))

        let destination = caseItem.dischargeDestination
        let needsAttention = destination == .snf || destination == .rehab
        let input = XLSXStyle(fill: .input, ruled: true)

        return [
            .text(caseItem.lastName, text),
            .text(caseItem.firstName, text),
            .date(caseItem.dateOfBirth, centeredDate),
            .number(caseItem.ageAtSurgery, centeredNumber),
            .text(caseItem.gender.rawValue, text),
            .text(caseItem.surgeon, text),
            .text(caseItem.procedures.joined(separator: "\n"), text),
            .date(caseItem.surgeryDate, centeredDate),
            .date(caseItem.dischargeDate, centeredDate),
            lengthOfStay(caseItem).map { XLSXCell.number($0, centeredNumber) } ?? XLSXCell(value: .empty, style: centeredNumber),
            .text(destination?.rawValue ?? "", XLSXStyle(fill: needsAttention ? .attention : base, ruled: true)),
            .text(caseItem.referringProvider, text),
            complicationsCell,
            .text(caseItem.dischargeNotes, text),
            XLSXCell(value: .empty, style: input),
            XLSXCell(value: .empty, style: input),
        ]
    }

    /// "5 patients · 2 with complications · 3 Home, 1 SNF, 1 Rehab · generated 11/09/2026 · Confidential: contains PHI"
    static func summary(for cases: [SurgicalCase], generatedAt: Date) -> String {
        var parts = ["\(cases.count) patient\(cases.count == 1 ? "" : "s")"]
        let withComplications = cases.filter { !$0.events.isEmpty }.count
        parts.append("\(withComplications) with complications")
        let destinations = DischargeDestination.allCases.compactMap { destination -> String? in
            let count = cases.filter { $0.dischargeDestination == destination }.count
            return count > 0 ? "\(count) \(destination.rawValue)" : nil
        }
        if !destinations.isEmpty {
            parts.append(destinations.joined(separator: ", "))
        }
        parts.append("generated \(DischargeListPDF.dateFormatter.string(from: generatedAt))")
        parts.append("Confidential: contains PHI")
        return parts.joined(separator: "  ·  ")
    }

    // MARK: Tristar format tab

    static let tristarHeader: [String] = {
        var header = ["First Name", "Last Name", "DOB", "Age", "Gender", "OR date", "DC date", "DC destination", "Referring provider"]
        header += (1...procedureSlots).map { "Procedure \($0)" }
        for index in 1...eventSlots {
            header += ["Postoperative Event #\(index)", "Subcategory Event #\(index)"]
        }
        header += (1...noteSlots).map { "Notes \($0)" }
        return header
    }()

    static let procedureSlots = 7
    static let eventSlots = 9
    static let noteSlots = 8

    /// Fits a list into a fixed number of slots; anything left over is joined into the last slot.
    static func slots(_ values: [String], count: Int, separator: String = "; ") -> [String] {
        guard values.count > count else {
            return values + Array(repeating: "", count: count - values.count)
        }
        return Array(values.prefix(count - 1)) + [values.dropFirst(count - 1).joined(separator: separator)]
    }

    static func tristarRow(for caseItem: SurgicalCase) -> [XLSXCell] {
        let date = XLSXStyle(format: .date)
        var row: [XLSXCell] = [
            .text(caseItem.firstName),
            .text(caseItem.lastName),
            .date(caseItem.dateOfBirth, date),
            .number(caseItem.ageAtSurgery, XLSXStyle(format: .integer)),
            .text(caseItem.gender.rawValue),
            .date(caseItem.surgeryDate, date),
            .date(caseItem.dischargeDate, date),
            .text(caseItem.dischargeDestination?.rawValue ?? ""),
            .text(caseItem.referringProvider),
        ]
        row += slots(caseItem.procedures, count: procedureSlots).map { XLSXCell.text($0) }

        // Category and subcategory in pairs; events past the ninth go in the last pair.
        let events = caseItem.sortedEvents
        let categories = slots(events.map(\.category), count: eventSlots)
        let subcategories = slots(events.map { $0.subcategory ?? "" }, count: eventSlots)
        for index in 0..<eventSlots {
            row += [XLSXCell.text(categories[index]), XLSXCell.text(subcategories[index])]
        }

        // Notes 1 is the discharge note; each complication's note follows, so nothing is lost.
        var notes: [String] = []
        if !caseItem.dischargeNotes.isEmpty {
            notes.append(caseItem.dischargeNotes)
        }
        notes += events.filter { !$0.note.isEmpty }.map { "\($0.summary) (\(shortDate($0.dateNoted))): \($0.note)" }
        row += slots(notes, count: noteSlots).map { XLSXCell.text($0) }
        return row
    }

    // MARK: Workbook

    static func workbook(cases: [SurgicalCase], week: DateInterval, generatedAt: Date = .now) -> XLSXWorkbook {
        let title = "Cardiac Surgery Discharge List: week of \(DischargeWeek.label(for: week))"

        var list = XLSXSheet(
            name: "Discharge list",
            preamble: [
                .text(title, XLSXStyle(font: .title)),
                .text(summary(for: cases, generatedAt: generatedAt), XLSXStyle(font: .subtitle)),
            ],
            columns: listColumns,
            headerStyle: XLSXStyle(font: .header, fill: .header),
            rows: cases.enumerated().map { listRow(for: $1, banded: $0 % 2 == 1) },
            frozenColumns: 2,
            dropdowns: [.init(column: followUpColumn, options: followUpOptions)],
            printHeader: "Confidential: contains protected health information"
        )
        if cases.isEmpty {
            list.rows = [[.text("No discharges this week.", XLSXStyle(font: .muted))]]
        }

        let tristar = XLSXSheet(
            name: "Tristar format",
            columns: tristarHeader.map { XLSXSheet.Column(title: $0, width: 14) },
            rows: cases.map(tristarRow(for:)),
            printHeader: "Confidential: contains protected health information"
        )

        return XLSXWorkbook(title: "Discharge list", sheets: [list, tristar], calendar: DischargeWeek.calendar)
    }

    static func render(cases: [SurgicalCase], week: DateInterval, generatedAt: Date = .now) -> Data {
        workbook(cases: cases, week: week, generatedAt: generatedAt).data()
    }

    private static let shortDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "MM/dd"
        return formatter
    }()

    private static func shortDate(_ date: Date) -> String {
        shortDateFormatter.string(from: date)
    }
}
