import AftieCore
import AftieDesign
import SwiftUI

/// Manual fallback: four fields — who, where, city, when. Works fully offline.
/// Also used to edit a manually-entered show.
struct ManualEntryView: View {
    @Environment(ShowStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    let status: EntryStatus
    let editing: Entry?
    let onSaved: (Entry) -> Void

    @State private var title: String
    @State private var venue: String
    @State private var city: String
    @State private var date: Date
    @State private var error: String?
    @FocusState private var field: Field?

    enum Field { case title, venue, city }

    init(prefill: String, status: EntryStatus, onSaved: @escaping (Entry) -> Void) {
        self.status = status
        self.editing = nil
        self.onSaved = onSaved
        _title = State(initialValue: prefill)
        _venue = State(initialValue: "")
        _city = State(initialValue: "")
        let today = Date.now
        _date = State(initialValue: status == .going ? Calendar.current.date(byAdding: .day, value: 7, to: today)! : today)
    }

    init(editing entry: Entry, onSaved: @escaping (Entry) -> Void) {
        self.status = entry.status
        self.editing = entry
        self.onSaved = onSaved
        _title = State(initialValue: entry.title)
        _venue = State(initialValue: entry.event?.venue?.name ?? "")
        _city = State(initialValue: entry.event?.venue?.city ?? "")
        _date = State(initialValue: entry.start.date(hour: 12))
    }

    private var day: ShowDay { ShowDay(date) }
    private var canSave: Bool { !title.trimmed.isEmpty }

    /// The date decides: a past date is "attended", today/future is "going".
    private var resolvedStatus: EntryStatus {
        let today = ShowDay.today()
        if day < today { return .attended }
        if day > today { return .going }
        return status
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack {
                    Kicker(editing == nil ? "Add by hand" : "Edit show", color: Ink.ember)
                    Spacer()
                    if editing != nil {
                        Button("Cancel") { dismiss() }.font(.subheadline.weight(.semibold)).foregroundStyle(Ink.dim)
                    }
                }

                LabeledField(label: "Artist or festival", text: $title, prompt: "Who", font: Typeface.display(36))
                    .focused($field, equals: .title)
                    .submitLabel(.next)
                    .onSubmit { field = .venue }
                LabeledField(label: "Venue", text: $venue, prompt: "Where (optional)")
                    .focused($field, equals: .venue)
                    .submitLabel(.next)
                    .onSubmit { field = .city }
                LabeledField(label: "City", text: $city, prompt: "City (optional)")
                    .focused($field, equals: .city)
                    .submitLabel(.done)
                    .onSubmit { field = nil }

                VStack(alignment: .leading, spacing: 8) {
                    Kicker("Date")
                    DatePicker("", selection: $date, displayedComponents: .date)
                        .datePickerStyle(.compact)
                        .labelsHidden()
                        .tint(Ink.ember)
                    Text(resolvedStatus == .going ? "Upcoming — we’ll start the countdown." : "In the past — it goes in your archive.")
                        .font(Typeface.serif(15, italic: true))
                        .foregroundStyle(Ink.faint)
                        .animation(.smooth, value: resolvedStatus)
                }

                if let error {
                    Text(error).font(.footnote).foregroundStyle(Ink.ember)
                }

                EmberButton(title: editing == nil ? "Add to my shows" : "Save", systemImage: editing == nil ? "plus" : "checkmark",
                            fullWidth: true, action: save)
                    .disabled(!canSave)
                    .opacity(canSave ? 1 : 0.4)
                    .padding(.top, 6)
            }
            .padding(20)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Ink.night.ignoresSafeArea())
        .toolbar(editing == nil ? .visible : .hidden, for: .navigationBar)
        .toolbarBackground(.hidden, for: .navigationBar)
        .onAppear { field = title.isEmpty ? .title : .venue }
    }

    private func save() {
        do {
            if let editing {
                try store.updateManualEvent(editing, title: title, venueName: venue, city: city, date: day)
                onSaved(editing)
                dismiss()
            } else {
                let entry = try store.addManual(title: title, venueName: venue, city: city, date: day, status: resolvedStatus)
                onSaved(entry)
            }
        } catch {
            self.error = error.localizedDescription
        }
    }
}

private struct LabeledField: View {
    let label: String
    @Binding var text: String
    let prompt: String
    var font: Font = Typeface.headline(24)

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Kicker(label)
            TextField("", text: $text, prompt: Text(prompt).foregroundStyle(Ink.faint))
                .font(font)
                .foregroundStyle(Ink.paper)
                .tint(Ink.ember)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
            Rule()
        }
    }
}
