import SwiftUI

/// Go through the call list once and choose who stays. Nothing is saved or deleted until the person confirms.
struct ReviewView: View {
    private enum Filter: String, CaseIterable { case new = "New", keep = "Keep", delete = "Delete" }
    private struct Item: Identifiable { let id: String, title: String, person: Person?, calls: Int }

    @Environment(Model.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var callers: [Caller] = []
    @State private var choices: [String: Decision] = [:]
    @State private var filter = Filter.new
    @State private var loading = true
    @State private var problem: String?
    @State private var confirming = false

    private func key(_ p: Person) -> String { p.contactID ?? p.numbers.first.map(PhoneNumber.digits) ?? Match.clean(p.name) }
    private func calls(_ p: Person) -> Int { callers.first { $0.person?.isSame(as: p) == true }?.calls ?? 0 }
    private func items(_ f: Filter) -> [Item] {
        switch f {
        case .new: callers.filter { $0.person.map { model.decision($0) == nil } ?? true }
                .map { c in Item(id: c.person.map(key) ?? "shared " + c.title, title: c.person.map(model.displayName) ?? c.title, person: c.person, calls: c.calls) }
        case .keep: model.kept.map { Item(id: key($0), title: model.displayName($0), person: $0, calls: calls($0)) }
        case .delete: model.people.map { Item(id: key($0), title: model.displayName($0), person: $0, calls: calls($0)) }
        }
    }
    /// Only what differs from the saved lists.
    private var changes: [(Person, Decision)] {
        Filter.allCases.flatMap(items).compactMap { i in
            guard let p = i.person, let d = choices[i.id], d != model.decision(p) else { return nil }
            return (p, d)
        }
    }
    private var deleting: Int { changes.count { $0.1 == .delete } }

    private var which: String {
        switch model.newCalls {
        case .all: "All their calls are deleted, including missed ones."
        case .exceptMissed, .exceptMissedDay: "The last call you answered from them and everything before it are deleted. Newer missed calls stay."
        case .missed: "Only their missed calls are deleted."
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if loading { ProgressView("Reading your calls…").frame(maxWidth: .infinity, maxHeight: .infinity) }
                else if let problem {
                    ContentUnavailableView {
                        Label("Can’t Read Your Calls", systemImage: "phone.badge.waveform")
                    } description: { Text(problem) } actions: { Button("Try Again") { Task { await load() } } }
                } else { list }
            }
            .navigationTitle("Review Calls")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(deleting > 0 ? "Save…" : "Save") { if deleting > 0 { confirming = true } else { save() } }.disabled(changes.isEmpty)
                }
            }
        }
        .frame(width: 460, height: 440)
        .task { await load() }
        .confirmationDialog(deleting == 1 ? "Delete calls with 1 person?" : "Delete calls with \(deleting) people?", isPresented: $confirming) {
            Button("Delete Calls", role: .destructive) { save() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(which + " They’re removed from all your devices, and you can’t undo this. "
                 + (model.autoEnabled ? "New calls are deleted automatically." : "To delete new calls too, turn on Automatic Cleanup."))
        }
    }

    private var list: some View {
        let shown = items(filter)
        return List {
            if model.discreet {
                LabeledContent("Names are hidden") { Button("Show Names") { model.discreet = false } }
            }
            ForEach(shown) { row($0) }
        }
        .overlay {
            if shown.isEmpty {
                switch filter {
                case .new: ContentUnavailableView("Nobody New", systemImage: "checkmark.circle", description: Text("You’ve decided on everyone in your call list."))
                case .keep: ContentUnavailableView("Nobody Yet", systemImage: "person.crop.circle.badge.checkmark", description: Text("People you keep appear here."))
                case .delete: ContentUnavailableView("Nobody Yet", systemImage: "trash", description: Text("People whose calls are deleted appear here."))
                }
            }
        }
        .safeAreaInset(edge: .top) {
            Picker("Show", selection: $filter) {
                ForEach(Filter.allCases, id: \.self) { Text("\($0.rawValue) (\(items($0).count))").tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().padding(.horizontal, 16).padding(.vertical, 8)
        }
        .safeAreaInset(edge: .bottom) {
            HStack {
                Text("Nothing is deleted until you save.").font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                if filter == .new, shown.contains(where: { $0.person != nil && choices[$0.id] == nil }) {
                    Button("Keep the Rest") { for i in shown where i.person != nil && choices[i.id] == nil { choices[i.id] = .keep } }
                        .help("Keep everyone you haven’t chosen for")
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 10).background(.bar)
        }
    }

    private func row(_ i: Item) -> some View {
        let name = model.discreet ? veiled(i.title) : i.title
        return HStack(spacing: 12) {
            Avatar(name: name)
            VStack(alignment: .leading, spacing: 2) {
                Text(PhoneNumber.looksLikeNumber(name) ? isolated(name) : name).lineLimit(1)
                Text(detail(i)).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            if let p = i.person {
                Picker("Choice for \(name)", selection: Binding(get: { choices[i.id] ?? model.decision(p) }, set: { choices[i.id] = $0 })) {
                    Text("Keep").tag(Decision?.some(.keep))
                    Text("Delete").tag(Decision?.some(.delete))
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
        }
        .padding(.vertical, 2)
    }
    private func detail(_ i: Item) -> LocalizedStringKey {
        if i.person == nil { return "More than one contact has this name" }
        return i.calls == 0 ? "No recent calls" : "^[\(i.calls) call](inflect: true)"
    }

    private func load() async {
        loading = true; problem = nil
        do { callers = try await model.callers() } catch { problem = error.localizedDescription }
        loading = false
    }
    private func save() { model.apply(changes); dismiss() }
}
