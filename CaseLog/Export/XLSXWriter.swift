import Foundation

/// A small Excel (.xlsx) writer with no third-party code. It supports what the discharge list
/// needs: several sheets of text, whole numbers and dates; a handful of fonts and fills; a
/// frozen header row with filters; dropdown columns; and landscape fit-to-width printing.
/// The workbook has no macros, so Outlook and Microsoft 365 open it without warnings.
struct XLSXWorkbook {
    /// Document title in File > Properties. Keep it free of PHI.
    var title: String
    var sheets: [XLSXSheet]
    /// The calendar whose day a `Date` falls on; the time of day is dropped.
    var calendar: Calendar = .current

    func data() -> Data {
        var styles = StyleTable()
        let sheetXML = sheets.map { $0.xml(styles: &styles, calendar: calendar) }

        var zip = ZipWriter()
        zip.add("[Content_Types].xml", contentTypes)
        zip.add("_rels/.rels", Self.rootRelationships)
        zip.add("docProps/core.xml", coreProperties)
        zip.add("xl/workbook.xml", workbook)
        zip.add("xl/_rels/workbook.xml.rels", workbookRelationships)
        zip.add("xl/styles.xml", styles.xml)
        for (index, xml) in sheetXML.enumerated() {
            zip.add("xl/worksheets/sheet\(index + 1).xml", xml)
        }
        return zip.finish()
    }

    // MARK: Helpers

    /// "A", "B", … "Z", "AA", … for a zero-based column index.
    static func columnLetter(_ index: Int) -> String {
        var number = index + 1
        var letters = ""
        while number > 0 {
            let remainder = (number - 1) % 26
            letters = String(UnicodeScalar(UInt8(65 + remainder))) + letters
            number = (number - 1) / 26
        }
        return letters
    }

    /// Days since Excel's epoch (Dec 30, 1899), for the calendar day the date falls on.
    static func excelSerial(for date: Date, calendar: Calendar) -> Int {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let day = utc.date(from: DateComponents(year: parts.year, month: parts.month, day: parts.day))!
        let epoch = utc.date(from: DateComponents(year: 1899, month: 12, day: 30))!
        return utc.dateComponents([.day], from: epoch, to: day).day ?? 0
    }

    /// Escapes text for XML and drops control characters that XML can't hold.
    static func escape(_ text: String) -> String {
        var out = ""
        out.reserveCapacity(text.count)
        for scalar in text.unicodeScalars {
            switch scalar {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "\t", "\n": out.unicodeScalars.append(scalar)
            case "\r": continue
            default:
                if scalar.value < 0x20 || scalar.value == 0xFFFE || scalar.value == 0xFFFF { continue }
                out.unicodeScalars.append(scalar)
            }
        }
        return out
    }

    // MARK: Package parts

    private var contentTypes: String {
        var xml = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">\
        <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>\
        <Default Extension="xml" ContentType="application/xml"/>\
        <Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>\
        <Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>\
        <Override PartName="/docProps/core.xml" ContentType="application/vnd.openxmlformats-package.core-properties+xml"/>
        """
        for index in sheets.indices {
            xml += "<Override PartName=\"/xl/worksheets/sheet\(index + 1).xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>"
        }
        return xml + "</Types>"
    }

    private static let rootRelationships = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
    <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>\
    <Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/>\
    </Relationships>
    """

    private var workbookRelationships: String {
        var xml = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
        """
        for index in sheets.indices {
            xml += "<Relationship Id=\"rId\(index + 1)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet\(index + 1).xml\"/>"
        }
        xml += "<Relationship Id=\"rId\(sheets.count + 1)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/>"
        return xml + "</Relationships>"
    }

    private var workbook: String {
        var xml = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">\
        <bookViews><workbookView activeTab="0"/></bookViews><sheets>
        """
        for (index, sheet) in sheets.enumerated() {
            xml += "<sheet name=\"\(Self.escape(sheet.name))\" sheetId=\"\(index + 1)\" r:id=\"rId\(index + 1)\"/>"
        }
        xml += "</sheets><definedNames>"
        for (index, sheet) in sheets.enumerated() {
            let quoted = "'" + sheet.name.replacingOccurrences(of: "'", with: "''") + "'"
            xml += "<definedName name=\"_xlnm._FilterDatabase\" localSheetId=\"\(index)\" hidden=\"1\">\(Self.escape(quoted + "!" + sheet.tableRange(absolute: true)))</definedName>"
            xml += "<definedName name=\"_xlnm.Print_Titles\" localSheetId=\"\(index)\">\(Self.escape(quoted))!$\(sheet.headerRow):$\(sheet.headerRow)</definedName>"
        }
        return xml + "</definedNames></workbook>"
    }

    private var coreProperties: String {
        """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" \
        xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:dcterms="http://purl.org/dc/terms/" \
        xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">\
        <dc:title>\(Self.escape(title))</dc:title><dc:creator>Case Log</dc:creator></cp:coreProperties>
        """
    }
}

// MARK: - Sheets and cells

struct XLSXStyle: Hashable {
    enum Font: Int, CaseIterable { case regular, bold, header, title, subtitle, alert, muted }
    enum Fill: Int, CaseIterable { case none, header, band, alert, attention, input }
    enum Align { case left, center }
    enum Format { case general, date, integer }

    var font: Font = .regular
    var fill: Fill = .none
    var align: Align = .left
    var format: Format = .general
    /// A thin rule under the cell, used for rows of the list.
    var ruled = false
}

struct XLSXCell {
    enum Value {
        case text(String)
        case number(Int)
        /// A calendar day, stored as a real Excel date so it sorts and filters.
        case date(Date)
        case empty
    }

    var value: Value
    var style = XLSXStyle()

    static func text(_ text: String, _ style: XLSXStyle = XLSXStyle()) -> XLSXCell {
        XLSXCell(value: .text(text), style: style)
    }

    static func number(_ number: Int, _ style: XLSXStyle = XLSXStyle(align: .center, format: .integer)) -> XLSXCell {
        XLSXCell(value: .number(number), style: style)
    }

    static func date(_ date: Date?, _ style: XLSXStyle = XLSXStyle(align: .center, format: .date)) -> XLSXCell {
        XLSXCell(value: date.map(Value.date) ?? .empty, style: style)
    }

    static let empty = XLSXCell(value: .empty)
}

struct XLSXSheet {
    struct Column {
        var title: String
        /// Width in Excel character units.
        var width: Double
        var align: XLSXStyle.Align = .left
    }

    struct Dropdown {
        var column: Int
        var options: [String]
    }

    var name: String
    /// Lines above the header row, such as a title and a summary. A blank row follows them.
    var preamble: [XLSXCell] = []
    var columns: [Column]
    var headerStyle = XLSXStyle(font: .bold)
    var rows: [[XLSXCell]]
    /// Columns kept in view while scrolling sideways.
    var frozenColumns = 0
    var dropdowns: [Dropdown] = []
    /// Extra empty rows the dropdowns cover, so rows the office adds get them too.
    var dropdownSpareRows = 50
    /// Printed at the top left of every page.
    var printHeader = ""

    var headerRow: Int { preamble.isEmpty ? 1 : preamble.count + 2 }
    private var lastRow: Int { headerRow + max(rows.count, 1) }
    private var lastColumn: String { XLSXWorkbook.columnLetter(max(columns.count, 1) - 1) }

    func tableRange(absolute: Bool) -> String {
        absolute
            ? "$A$\(headerRow):$\(lastColumn)$\(lastRow)"
            : "A\(headerRow):\(lastColumn)\(lastRow)"
    }

    /// Row height in points for wrapped text, estimated from line breaks and column widths.
    /// Excel and Numbers don't always resize rows themselves when a file is opened.
    func rowHeight(_ row: [XLSXCell]) -> Int {
        var lines = 1
        for (index, cell) in row.enumerated() where index < columns.count {
            guard case .text(let text) = cell.value, !text.isEmpty else { continue }
            let perLine = max(Int(columns[index].width * 1.1), 1)
            let count = text.split(separator: "\n", omittingEmptySubsequences: false)
                .reduce(0) { $0 + max(1, ($1.count + perLine - 1) / perLine) }
            lines = max(lines, count)
        }
        return lines * 15 + 2
    }

    fileprivate func xml(styles: inout StyleTable, calendar: Calendar) -> String {
        func cellXML(_ cell: XLSXCell, _ reference: String) -> String {
            let s = styles.index(for: cell.style)
            switch cell.value {
            case .empty, .text(""):
                // A blank cell is only written when it carries a fill, so the rows stay shaded.
                return cell.style.fill == .none && !cell.style.ruled ? "" : "<c r=\"\(reference)\" s=\"\(s)\"/>"
            case .text(let value):
                return "<c r=\"\(reference)\" s=\"\(s)\" t=\"inlineStr\"><is><t xml:space=\"preserve\">\(XLSXWorkbook.escape(value))</t></is></c>"
            case .number(let value):
                return "<c r=\"\(reference)\" s=\"\(s)\"><v>\(value)</v></c>"
            case .date(let value):
                return "<c r=\"\(reference)\" s=\"\(s)\"><v>\(XLSXWorkbook.excelSerial(for: value, calendar: calendar))</v></c>"
            }
        }

        let topLeft = "\(XLSXWorkbook.columnLetter(frozenColumns))\(headerRow + 1)"
        let pane = frozenColumns > 0
            ? "<pane xSplit=\"\(frozenColumns)\" ySplit=\"\(headerRow)\" topLeftCell=\"\(topLeft)\" activePane=\"bottomRight\" state=\"frozen\"/><selection pane=\"bottomRight\" activeCell=\"\(topLeft)\" sqref=\"\(topLeft)\"/>"
            : "<pane ySplit=\"\(headerRow)\" topLeftCell=\"\(topLeft)\" activePane=\"bottomLeft\" state=\"frozen\"/><selection pane=\"bottomLeft\" activeCell=\"\(topLeft)\" sqref=\"\(topLeft)\"/>"

        var xml = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">\
        <sheetPr><pageSetUpPr fitToPage="1"/></sheetPr>\
        <dimension ref="A1:\(lastColumn)\(lastRow)"/>\
        <sheetViews><sheetView workbookViewId="0">\(pane)</sheetView></sheetViews>\
        <sheetFormatPr defaultRowHeight="15"/><cols>
        """
        for (index, column) in columns.enumerated() {
            xml += "<col min=\"\(index + 1)\" max=\"\(index + 1)\" width=\"\(column.width)\" customWidth=\"1\"/>"
        }
        xml += "</cols><sheetData>"

        for (index, cell) in preamble.enumerated() {
            let height = cell.style.font == .title ? " ht=\"24\" customHeight=\"1\"" : ""
            xml += "<row r=\"\(index + 1)\"\(height)>\(cellXML(cell, "A\(index + 1)"))</row>"
        }

        xml += "<row r=\"\(headerRow)\" ht=\"32\" customHeight=\"1\">"
        for (index, column) in columns.enumerated() {
            var style = headerStyle
            style.align = column.align
            xml += cellXML(.text(column.title, style), "\(XLSXWorkbook.columnLetter(index))\(headerRow)")
        }
        xml += "</row>"

        for (rowIndex, row) in rows.enumerated() {
            let number = headerRow + 1 + rowIndex
            xml += "<row r=\"\(number)\" ht=\"\(rowHeight(row))\">"
            for (columnIndex, cell) in row.enumerated() {
                xml += cellXML(cell, "\(XLSXWorkbook.columnLetter(columnIndex))\(number)")
            }
            xml += "</row>"
        }
        xml += "</sheetData>"
        xml += "<autoFilter ref=\"\(tableRange(absolute: false))\"/>"

        if !dropdowns.isEmpty {
            xml += "<dataValidations count=\"\(dropdowns.count)\">"
            let last = headerRow + rows.count + dropdownSpareRows
            for dropdown in dropdowns {
                let letter = XLSXWorkbook.columnLetter(dropdown.column)
                let list = "\"" + dropdown.options.joined(separator: ",") + "\""
                xml += "<dataValidation type=\"list\" allowBlank=\"1\" showErrorMessage=\"1\" sqref=\"\(letter)\(headerRow + 1):\(letter)\(last)\"><formula1>\(XLSXWorkbook.escape(list))</formula1></dataValidation>"
            }
            xml += "</dataValidations>"
        }

        xml += "<pageMargins left=\"0.3\" right=\"0.3\" top=\"0.6\" bottom=\"0.6\" header=\"0.3\" footer=\"0.3\"/>"
        xml += "<pageSetup orientation=\"landscape\" fitToWidth=\"1\" fitToHeight=\"0\"/>"
        xml += "<headerFooter>"
        if !printHeader.isEmpty {
            // In header text "&" starts a code, so a literal one is doubled.
            let text = printHeader.replacingOccurrences(of: "&", with: "&&")
            xml += "<oddHeader>\(XLSXWorkbook.escape("&L" + text))</oddHeader>"
        }
        xml += "<oddFooter>&amp;RPage &amp;P of &amp;N</oddFooter></headerFooter>"
        return xml + "</worksheet>"
    }
}

// MARK: - Styles

/// Collects each distinct cell style as it is used, and writes styles.xml.
private struct StyleTable {
    private(set) var styles: [XLSXStyle] = [XLSXStyle()]
    private var indexes: [XLSXStyle: Int] = [XLSXStyle(): 0]

    mutating func index(for style: XLSXStyle) -> Int {
        if let index = indexes[style] { return index }
        styles.append(style)
        indexes[style] = styles.count - 1
        return styles.count - 1
    }

    private static func fontXML(_ font: XLSXStyle.Font) -> String {
        switch font {
        case .regular: return "<font><sz val=\"11\"/><name val=\"Calibri\"/><family val=\"2\"/></font>"
        case .bold: return "<font><b/><sz val=\"11\"/><name val=\"Calibri\"/><family val=\"2\"/></font>"
        case .header: return "<font><b/><sz val=\"11\"/><color rgb=\"FFFFFFFF\"/><name val=\"Calibri\"/><family val=\"2\"/></font>"
        case .title: return "<font><b/><sz val=\"16\"/><color rgb=\"FF1F3864\"/><name val=\"Calibri\"/><family val=\"2\"/></font>"
        case .subtitle: return "<font><i/><sz val=\"10\"/><color rgb=\"FF7F7F7F\"/><name val=\"Calibri\"/><family val=\"2\"/></font>"
        case .alert: return "<font><sz val=\"11\"/><color rgb=\"FF9C0006\"/><name val=\"Calibri\"/><family val=\"2\"/></font>"
        case .muted: return "<font><sz val=\"11\"/><color rgb=\"FF7F7F7F\"/><name val=\"Calibri\"/><family val=\"2\"/></font>"
        }
    }

    /// Fill ids 0 and 1 are reserved by Excel, so `Fill.none` is 0 and the rest start at 2.
    private static func fillID(_ fill: XLSXStyle.Fill) -> Int {
        fill == .none ? 0 : fill.rawValue + 1
    }

    private static func fillColor(_ fill: XLSXStyle.Fill) -> String? {
        switch fill {
        case .none: return nil
        case .header: return "FF1F3864"
        case .band: return "FFEEF3FA"
        case .alert: return "FFFCE4E4"
        case .attention: return "FFFFF2CC"
        case .input: return "FFFFFBEA"
        }
    }

    private static func numberFormatID(_ format: XLSXStyle.Format) -> Int {
        switch format {
        case .general: return 0
        case .date: return 164
        case .integer: return 1
        }
    }

    var xml: String {
        var xml = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">\
        <numFmts count="1"><numFmt numFmtId="164" formatCode="mm/dd/yyyy"/></numFmts>
        """
        xml += "<fonts count=\"\(XLSXStyle.Font.allCases.count)\">"
        xml += XLSXStyle.Font.allCases.map(Self.fontXML).joined()
        xml += "</fonts>"

        let fills = XLSXStyle.Fill.allCases.filter { $0 != .none }
        xml += "<fills count=\"\(fills.count + 2)\"><fill><patternFill patternType=\"none\"/></fill><fill><patternFill patternType=\"gray125\"/></fill>"
        for fill in fills {
            xml += "<fill><patternFill patternType=\"solid\"><fgColor rgb=\"\(Self.fillColor(fill)!)\"/><bgColor indexed=\"64\"/></patternFill></fill>"
        }
        xml += "</fills>"

        xml += "<borders count=\"2\"><border><left/><right/><top/><bottom/><diagonal/></border>"
        xml += "<border><left/><right/><top/><bottom style=\"thin\"><color rgb=\"FFBFC9D9\"/></bottom><diagonal/></border></borders>"
        xml += "<cellStyleXfs count=\"1\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\"/></cellStyleXfs>"

        xml += "<cellXfs count=\"\(styles.count)\">"
        for (index, style) in styles.enumerated() {
            if index == 0 {
                xml += "<xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\"/>"
                continue
            }
            let border = style.ruled ? 1 : 0
            let horizontal = style.align == .center ? " horizontal=\"center\"" : ""
            xml += "<xf numFmtId=\"\(Self.numberFormatID(style.format))\" fontId=\"\(style.font.rawValue)\" fillId=\"\(Self.fillID(style.fill))\" borderId=\"\(border)\" xfId=\"0\""
            xml += " applyNumberFormat=\"1\" applyFont=\"1\" applyFill=\"1\" applyBorder=\"1\" applyAlignment=\"1\">"
            if style.font == .title || style.font == .subtitle {
                xml += "<alignment vertical=\"center\"/></xf>"
            } else {
                xml += "<alignment\(horizontal) vertical=\"top\" wrapText=\"1\"/></xf>"
            }
        }
        xml += "</cellXfs>"
        xml += "<cellStyles count=\"1\"><cellStyle name=\"Normal\" xfId=\"0\" builtinId=\"0\"/></cellStyles>"
        return xml + "</styleSheet>"
    }
}

// MARK: - ZIP

/// Writes an uncompressed ("stored") ZIP archive, which is all an .xlsx needs.
struct ZipWriter {
    private var body = Data()
    private var directory = Data()
    private var count: UInt16 = 0

    // Fixed timestamp (Jan 1, 1980) so the file reveals nothing about when it was made.
    private static let dosTime: UInt16 = 0
    private static let dosDate: UInt16 = (1 << 5) | 1

    mutating func add(_ name: String, _ text: String) {
        add(name, Data(text.utf8))
    }

    mutating func add(_ name: String, _ data: Data) {
        let nameBytes = Data(name.utf8)
        let crc = CRC32.checksum(data)
        let offset = UInt32(body.count)

        body.appendLE(UInt32(0x0403_4B50)) // local file header
        body.appendLE(UInt16(20))          // version needed
        body.appendLE(UInt16(0x0800))      // flags: UTF-8 names
        body.appendLE(UInt16(0))           // method: stored
        body.appendLE(Self.dosTime)
        body.appendLE(Self.dosDate)
        body.appendLE(crc)
        body.appendLE(UInt32(data.count))  // compressed size
        body.appendLE(UInt32(data.count))  // uncompressed size
        body.appendLE(UInt16(nameBytes.count))
        body.appendLE(UInt16(0))           // extra field length
        body.append(nameBytes)
        body.append(data)

        directory.appendLE(UInt32(0x0201_4B50)) // central directory header
        directory.appendLE(UInt16(20))          // version made by
        directory.appendLE(UInt16(20))          // version needed
        directory.appendLE(UInt16(0x0800))
        directory.appendLE(UInt16(0))
        directory.appendLE(Self.dosTime)
        directory.appendLE(Self.dosDate)
        directory.appendLE(crc)
        directory.appendLE(UInt32(data.count))
        directory.appendLE(UInt32(data.count))
        directory.appendLE(UInt16(nameBytes.count))
        directory.appendLE(UInt16(0))           // extra
        directory.appendLE(UInt16(0))           // comment
        directory.appendLE(UInt16(0))           // disk number
        directory.appendLE(UInt16(0))           // internal attributes
        directory.appendLE(UInt32(0))           // external attributes
        directory.appendLE(offset)
        directory.append(nameBytes)
        count += 1
    }

    func finish() -> Data {
        var out = body
        out.append(directory)
        out.appendLE(UInt32(0x0605_4B50)) // end of central directory
        out.appendLE(UInt16(0))
        out.appendLE(UInt16(0))
        out.appendLE(count)
        out.appendLE(count)
        out.appendLE(UInt32(directory.count))
        out.appendLE(UInt32(body.count))
        out.appendLE(UInt16(0))
        return out
    }
}

enum CRC32 {
    private static let table: [UInt32] = (0..<256).map { index in
        var value = UInt32(index)
        for _ in 0..<8 {
            value = (value & 1) != 0 ? (0xEDB8_8320 ^ (value >> 1)) : (value >> 1)
        }
        return value
    }

    static func checksum(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFF_FFFF
    }
}

private extension Data {
    mutating func appendLE(_ value: UInt16) {
        append(UInt8(value & 0xFF))
        append(UInt8(value >> 8))
    }

    mutating func appendLE(_ value: UInt32) {
        append(UInt8(value & 0xFF))
        append(UInt8((value >> 8) & 0xFF))
        append(UInt8((value >> 16) & 0xFF))
        append(UInt8(value >> 24))
    }
}
