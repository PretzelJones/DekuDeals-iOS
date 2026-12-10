import SwiftUI

/// The sorts a list page offers, as a list with a check on the current one.
struct SortSheet: View {
    @ObservedObject var page: WebPage
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(page.controls?.sorts ?? []) { sort in
                Button { page.go(sort.href, closing: true) } label: {
                    HStack {
                        Text(sort.title).foregroundStyle(.primary)
                        Spacer()
                        if sort.active == true { Image(systemName: "checkmark").foregroundStyle(Theme.blue) }
                    }
                }
            }
            .navigationTitle("Sort by")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}

/// All / Digital / Physical, as the fourth control of a list page.
struct FormatSheet: View {
    @ObservedObject var page: WebPage
    @ObservedObject private var choice: FormatChoice
    @Environment(\.dismiss) private var dismiss

    init(page: WebPage) {
        self.page = page
        _choice = ObservedObject(wrappedValue: page.choice)
    }

    var body: some View {
        NavigationStack {
            List(Format.allCases) { format in
                Button { choice.format = format; page.panel = nil } label: {
                    HStack {
                        Text(format.title).foregroundStyle(.primary)
                        Spacer()
                        if choice.format == format { Image(systemName: "checkmark").foregroundStyle(Theme.blue) }
                    }
                }
            }
            .navigationTitle("Format")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.height(300)])
    }
}

/// The filters on a list page: the ones in use (tap to remove), then each group of choices, with the app's
/// All / Digital / Physical choice under Platform. A group the site offers both as choices and as typed values (price,
/// rating) is one row. The sheet stays open while filters change, until it is swiped away or Done is tapped.
struct FiltersSheet: View {
    @ObservedObject var page: WebPage
    @ObservedObject private var choice: FormatChoice
    @Environment(\.dismiss) private var dismiss
    @State private var path: [String] = []

    init(page: WebPage) {
        self.page = page
        _choice = ObservedObject(wrappedValue: page.choice)
    }

    private static let formatRow = "app.format"

    var body: some View {
        NavigationStack(path: $path) {
            Form {
                let controls = page.controls
                let chips = page.chips
                if !chips.isEmpty || format.inUse {
                    Section("In use") {
                        if let chosen = format, chosen != .all {
                            Button { choice.format = .all } label: {
                                HStack {
                                    Text("Format: \(chosen.title)").foregroundStyle(.primary)
                                    Spacer()
                                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                                }
                            }
                        }
                        ForEach(chips) { chip in
                            Button { page.go(chip.href) } label: {
                                HStack {
                                    Text("\(chip.label): \(chosenTitles(chip.label) ?? chip.value)").foregroundStyle(.primary)
                                    Spacer()
                                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                                }
                            }
                        }
                        Button("Clear all filters", role: .destructive) { page.clearFilters() }
                    }
                }
                Section("Filters") {
                    let rows = page.facetRows
                    let formatAt = format == nil ? -1 : (rows.firstIndex { $0.facet.title == "Platform" }).map { $0 + 1 } ?? 0
                    ForEach(Array(rows.enumerated()), id: \.element.facet.title) { index, row in
                        if index == formatAt { formatLink }
                        NavigationLink(value: row.facet.title) {
                            HStack {
                                Text(row.facet.title)
                                Spacer()
                                if let detail = detail(of: row) { Text(detail).foregroundStyle(.secondary).lineLimit(1) }
                            }
                        }
                    }
                    if formatAt == rows.count { formatLink }
                    ForEach(fieldFacets.filter { facet in !rows.contains { $0.facet.title == facet.title } }) { facet in
                        NavigationLink(facet.title, value: facet.title)
                    }
                }
            }
            .navigationTitle("Filters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .navigationDestination(for: String.self) { title in destination(title) }
            .overlay(alignment: .top) {
                if page.loading { ProgressView().progressViewStyle(.linear).tint(Theme.blue) }
            }
        }
        .presentationDetents([.medium, .large])
    }

    /// The names chosen in a group that takes several (Platform, Store), when there is the group to name them from.
    private func chosenTitles(_ title: String) -> String? {
        guard let key = WebPage.multiKeys[title],
              let facet = page.facetRows.first(where: { $0.facet.title == title })?.facet else { return nil }
        let chosen = Set(page.values(of: key))
        let titles = facet.items.filter { $0.key == key && $0.value.map(chosen.contains) == true }.map(\.title)
        return titles.isEmpty ? nil : titles.joined(separator: ", ")
    }

    /// What a row shows on the right: the choice in use (every chosen one for Platform and Store).
    private func detail(of row: (facet: ListControls.Facet, current: ListControls.Chip?)) -> String? {
        chosenTitles(row.facet.title) ?? row.current?.value
    }

    /// The facets with typed values.
    private var fieldFacets: [ListControls.Facet] { (page.controls?.facets ?? []).filter { $0.form >= 0 } }

    /// The format in the list's address (All when it has none); nil on pages that don't take one.
    private var format: Format? { page.url.flatMap(FormatURL.format(of:)) }

    private var formatLink: some View {
        NavigationLink(value: Self.formatRow) {
            HStack {
                Text("Format")
                Spacer()
                if let chosen = format, chosen != .all { Text(chosen.title).foregroundStyle(.secondary) }
            }
        }
    }

    @ViewBuilder private func destination(_ title: String) -> some View {
        let row = page.facetRows.first { $0.facet.title == title }
        let fields = fieldFacets.first { $0.title == title }
        if title == Self.formatRow {
            List([Format.digital, .physical]) { option in
                Button { choice.format = option; path = [] } label: {
                    HStack {
                        Text(option.title).foregroundStyle(.primary)
                        Spacer()
                        if format == option { Image(systemName: "checkmark").foregroundStyle(Theme.blue) }
                    }
                }
            }
            .navigationTitle("Format")
            .navigationBarTitleDisplayMode(.inline)
        } else if let row, let key = WebPage.multiKeys[title], row.facet.items.contains(where: { $0.key == key }) {
            // Several platforms (or stores) can be chosen at once; the sheet stays on the list while they are.
            let chosen = page.values(of: key)
            let values = row.facet.items.filter { $0.key == key }.compactMap(\.value)
            List {
                ForEach(row.facet.items.filter { $0.key == key }) { item in
                    let on = item.value.map(chosen.contains) == true
                    Button {
                        guard let value = item.value else { return }
                        page.setValues(values.filter { $0 == value ? !on : chosen.contains($0) }, of: key)
                    } label: {
                        HStack {
                            Text(item.title).foregroundStyle(.primary)
                            Spacer()
                            if on { Image(systemName: "checkmark").foregroundStyle(Theme.blue) }
                        }
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
        } else if row != nil || fields != nil {
            Form {
                if let row {
                    Section {
                        if let current = row.current {
                            Button { page.go(current.href); path = [] } label: { Text("Any").foregroundStyle(.primary) }
                        }
                        ForEach(row.facet.items) { item in
                            Button {
                                if let key = item.key, let value = item.value { page.setFilter(key: key, value: value) } else { page.go(item.href) }
                                path = []
                            } label: {
                                HStack {
                                    Text(item.title).foregroundStyle(.primary)
                                    Spacer()
                                    if row.current?.value == item.title { Image(systemName: "checkmark").foregroundStyle(Theme.blue) }
                                }
                            }
                        }
                    }
                }
                if let fields {
                    FieldRows(page: page, facet: fields, header: row == nil ? nil : "Custom") { path = [] }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

/// A facet's typed values (price range, minimum rating) and its Apply button, as a section of a form.
private struct FieldRows: View {
    @ObservedObject var page: WebPage
    let facet: ListControls.Facet
    let header: String?
    let applied: () -> Void
    @State private var values: [String: String] = [:]

    var body: some View {
        Section {
            ForEach(facet.fields, id: \.name) { field in
                TextField(field.placeholder.isEmpty ? facet.title : field.placeholder, text: Binding(
                    get: { values[field.name] ?? "" }, set: { values[field.name] = $0 }))
                    .keyboardType(.decimalPad)
            }
            Button("Apply") { page.applyForm(facet.form, values: values); applied() }
                .disabled(values.values.allSatisfy { $0.trimmingCharacters(in: .whitespaces).isEmpty })
        } header: {
            if let header { Text(header) }
        }
    }
}
