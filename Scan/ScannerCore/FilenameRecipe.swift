import Foundation

/// The file name builder: a date and a title, joined by a hyphen. It reads
/// and writes `ExportSettings.filenameTemplate`, so a template typed by hand
/// keeps working; one the builder cannot express is shown as custom.
struct FilenameRecipe: Hashable, Sendable {
    enum DatePart: String, CaseIterable, Identifiable, Sendable {
        case documentDate, scanDate, noDate
        var id: String { rawValue }
        var token: String {
            switch self {
            case .documentDate: "{docdate}"
            case .scanDate: "{date}"
            case .noDate: ""
            }
        }
    }

    enum TitlePart: String, CaseIterable, Identifiable, Sendable {
        /// The short title Apple Intelligence proposes (`{name}`).
        case summary
        case typeSenderSubject
        case senderTypeSubject
        case noTitle
        var id: String { rawValue }
        var tokens: String {
            switch self {
            case .summary: "{name}"
            case .typeSenderSubject: "{type} {sender} {subject}"
            case .senderTypeSubject: "{sender} {type} {subject}"
            case .noTitle: ""
            }
        }
    }

    var date: DatePart
    var title: TitlePart

    /// What a profile gets when its custom template is first changed in the builder.
    static let standard = FilenameRecipe(date: .documentDate, title: .summary)

    var template: String { [date.token, title.tokens].filter { !$0.isEmpty }.joined(separator: "-") }

    /// nil when the template is not one the builder writes.
    init?(template: String) {
        let trimmed = template.trimmingCharacters(in: .whitespaces)
        for date in DatePart.allCases {
            for title in TitlePart.allCases where FilenameRecipe(date: date, title: title).template == trimmed {
                self.init(date: date, title: title)
                return
            }
        }
        return nil
    }

    init(date: DatePart, title: TitlePart) { self.date = date; self.title = title }

    /// Date formats offered in the builder; others stay editable as text.
    static let dateFormats = ["yyyy-MM-dd", "dd.MM.yyyy", "yyyyMMdd", "yyyy_MM_dd"]

    /// A made-up receipt that shows what a profile's settings produce.
    static let exampleDate = DateComponents(calendar: Calendar(identifier: .gregorian), year: 2026, month: 4, day: 26, hour: 12).date!
    static let exampleNaming = DocumentNaming(
        name: "Stadtwerke Rechnung Müllgebühren",
        metadata: DocumentMetadata(date: "2026-04-26", sender: "Stadtwerke", type: "Rechnung", subject: "Müllgebühren")
    )

    static func example(for export: ExportSettings) -> String {
        ScanOutputWriter.renderName(export, date: exampleDate, naming: exampleNaming, page: nil, side: nil)
    }
}
