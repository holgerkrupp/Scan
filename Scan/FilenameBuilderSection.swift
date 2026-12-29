import SwiftUI

/// Builds a profile's file name from a date and a title, with an example
/// of the result; the raw template stays available under Template.
struct FilenameBuilderSection: View {
    @Binding var export: ExportSettings

    private var recipe: FilenameRecipe? { FilenameRecipe(template: export.filenameTemplate) }

    var body: some View {
        Section("File name") {
            Picker("Date", selection: datePart) {
                Text("Date of the document").tag(Optional(FilenameRecipe.DatePart.documentDate))
                Text("Date of the scan").tag(Optional(FilenameRecipe.DatePart.scanDate))
                Text("No date").tag(Optional(FilenameRecipe.DatePart.noDate))
                if recipe == nil { Text("Custom").tag(nil as FilenameRecipe.DatePart?) }
            }
            if recipe?.date != .noDate {
                Picker("Date format", selection: dateFormat) {
                    ForEach(FilenameRecipe.dateFormats, id: \.self) { Text(verbatim: example(of: $0)).tag($0) }
                    if !FilenameRecipe.dateFormats.contains(dateFormat.wrappedValue) { Text("Custom").tag(dateFormat.wrappedValue) }
                }
            }
            Picker("Title", selection: titlePart) {
                Text("Summary").tag(Optional(FilenameRecipe.TitlePart.summary))
                Text("Type, sender, subject").tag(Optional(FilenameRecipe.TitlePart.typeSenderSubject))
                Text("Sender, type, subject").tag(Optional(FilenameRecipe.TitlePart.senderTypeSubject))
                Text("No title").tag(Optional(FilenameRecipe.TitlePart.noTitle))
                if recipe == nil { Text("Custom").tag(nil as FilenameRecipe.TitlePart?) }
            }
            if !export.combinesPages {
                Picker("Content analysis", selection: $export.filenameAnalysis) {
                    Text("Per file").tag(FilenameAnalysis.perFile)
                    Text("Once per batch").tag(FilenameAnalysis.batch)
                }
                .disabled(!export.usesDocumentContent)
            }
            Picker("Name style", selection: $export.filenameStyle) {
                Text("As written").tag(FilenameStyle.asWritten)
                Text(verbatim: "lowercase-with-hyphens").tag(FilenameStyle.lowercaseHyphens)
            }
            LabeledContent("Example") {
                Text(verbatim: FilenameRecipe.example(for: export) + "." + export.outputFormat.fileExtension)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            if let reason = FoundationModelNameSuggester.unavailableReason, recipe?.title != .noTitle {
                Text("\(reason) The title stays empty or becomes \"\(DocumentName.fallback)\"; the date of the document still works.").font(.caption).foregroundStyle(.orange)
            } else {
                Text("The title is written on this Mac by Apple Intelligence from the document's text. The date of the document is the date it was written, or the scan date when none is found.").font(.caption).foregroundStyle(.secondary)
            }
            DisclosureGroup("Template") {
                TextField("Filename template", text: $export.filenameTemplate)
                Text("Use / to create subfolders. For example, {sender}/{name} saves each scan in the sender’s folder.").font(.caption).foregroundStyle(.secondary)
                Text("Tokens: {date}, {time}, {name}, {docdate}, {sender}, {type}, {subject}, {person}, {page}, {side}").font(.caption).foregroundStyle(.secondary)
                TextField("Date format", text: $export.dateFormat, prompt: Text(verbatim: ExportSettings.defaultDateFormat))
                TextField("Time format", text: $export.timeFormat, prompt: Text(verbatim: ExportSettings.defaultTimeFormat))
                Text("For {date}, {docdate} and {time}: yyyy = year, MM = month, dd = day, HH = hour, mm = minute, ss = second; for example dd.MM.yyyy. Empty uses the default.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var datePart: Binding<FilenameRecipe.DatePart?> {
        Binding(get: { recipe?.date }, set: { part in
            guard let part else { return }
            var updated = recipe ?? .standard; updated.date = part; export.filenameTemplate = updated.template
        })
    }

    private var titlePart: Binding<FilenameRecipe.TitlePart?> {
        Binding(get: { recipe?.title }, set: { part in
            guard let part else { return }
            var updated = recipe ?? .standard; updated.title = part; export.filenameTemplate = updated.template
        })
    }

    /// An empty format means the default one.
    private var dateFormat: Binding<String> {
        Binding(get: { export.dateFormat.trimmingCharacters(in: .whitespaces).isEmpty ? ExportSettings.defaultDateFormat : export.dateFormat }, set: { export.dateFormat = $0 })
    }

    private func example(of format: String) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = format
        return formatter.string(from: FilenameRecipe.exampleDate)
    }
}
