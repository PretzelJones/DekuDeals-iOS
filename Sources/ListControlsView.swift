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

/// The filters on a list page: the ones in use (tap to remove), then each group of choices. The sheet stays open
/// while filters change, until it is swiped away or Done is tapped.
struct FiltersSheet: View {
    @ObservedObject var page: WebPage
    @Environment(\.dismiss) private var dismiss
    @State private var path: [String] = []

    var body: some View {
        NavigationStack(path: $path) {
            Form {
                let controls = page.controls
                if let chips = controls?.chips, !chips.isEmpty {
                    Section("In use") {
                        ForEach(chips) { chip in
                            Button { page.go(chip.href) } label: {
                                HStack {
                                    Text("\(chip.label): \(chip.value)").foregroundStyle(.primary)
                                    Spacer()
                                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                                }
                            }
                        }
                        Button("Clear all filters", role: .destructive) { page.clearFilters() }
                    }
                }
                Section("Filters") {
                    ForEach(page.facetRows, id: \.facet.title) { row in
                        NavigationLink(value: row.facet.title) {
                            HStack {
                                Text(row.facet.title)
                                Spacer()
                                if let current = row.current { Text(current.value).foregroundStyle(.secondary).lineLimit(1) }
                            }
                        }
                    }
                    ForEach((controls?.facets ?? []).filter { $0.form >= 0 }) { facet in
                        NavigationLink(facet.title, value: facet.title)
                    }
                }
            }
            .navigationTitle("Filters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .navigationDestination(for: String.self) { title in
                if let facet = page.controls?.facets.first(where: { $0.title == title && $0.form >= 0 }) {
                    FieldFacet(page: page, facet: facet) { path = [] }
                } else if let row = page.facetRows.first(where: { $0.facet.title == title }) {
                    List {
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
                    .navigationTitle(row.facet.title)
                    .navigationBarTitleDisplayMode(.inline)
                }
            }
            .overlay(alignment: .top) {
                if page.loading { ProgressView().progressViewStyle(.linear).tint(Theme.blue) }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// A facet with typed values (price range, minimum rating).
private struct FieldFacet: View {
    @ObservedObject var page: WebPage
    let facet: ListControls.Facet
    let applied: () -> Void
    @State private var values: [String: String] = [:]

    var body: some View {
        Form {
            ForEach(facet.fields, id: \.name) { field in
                TextField(field.placeholder.isEmpty ? facet.title : field.placeholder, text: Binding(
                    get: { values[field.name] ?? "" }, set: { values[field.name] = $0 }))
                    .keyboardType(.decimalPad)
            }
            Button("Apply") { page.applyForm(facet.form, values: values); applied() }
                .disabled(values.values.allSatisfy { $0.trimmingCharacters(in: .whitespaces).isEmpty })
        }
        .navigationTitle(facet.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
