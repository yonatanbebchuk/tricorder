@preconcurrency import House
import SwiftUI

// Tricorder's own pieces: what the pages show of the record, each put together from the house's. A page is put together
// from these and the house's and draws nothing of its own.

extension Status {
    var color: Color {
        switch self {
        case .done: House.Tint.good
        case .failed: House.Tint.bad
        case .interrupted: House.Tint.attention
        case .running: House.Ink.selected
        default: House.Ink.quiet
        }
    }
}

/// Where a run, a stage or a set of frames stands: a dot in its colour and the word.
struct StatusLabel: View {
    let status: Status
    var body: some View { HouseLabel(text: status.rawValue, dot: status.color) }
}

/// A sentence about something that needs a look.
struct Warning: View {
    let text: String
    var body: some View { HouseState(.attention, text) }
}

/// Tabular figures and ids, in the house's own face.
extension Font {
    static var figures: Font { House.Face.text(House.Face.caption + 1).monospacedDigit() }
    static var quietLine: Font { House.Face.text(House.Face.caption + 1) }
    static var line: Font { House.Face.text(House.Face.body) }
}

/// The head of a thing's page: its kind and its state over its name, and one quiet line.
struct ThingHeader<Extra: View>: View {
    let name: String
    var line: String = ""
    @ViewBuilder var extra: () -> Extra

    var body: some View {
        VStack(alignment: .leading, spacing: House.Space.xs) {
            HStack(alignment: .firstTextBaseline, spacing: House.Space.md) {
                Text(name).font(House.Face.display(House.Face.name)).foregroundStyle(House.Ink.selected).lineLimit(2).textSelection(.enabled)
                extra()
            }
            if !line.isEmpty { Text(line).font(.line).foregroundStyle(House.Ink.quiet) }
        }
    }
}
extension ThingHeader where Extra == EmptyView {
    init(name: String, line: String = "") { self.init(name: name, line: line) { EmptyView() } }
}

/// One of the record's things on a list: a small picture or its glyph, its name, a quiet line, and at the edge when.
struct RecordRow<Lead: View>: View {
    let title: String
    var line: String = ""
    var status: Status? = nil
    var trailing: String = ""
    let action: () -> Void
    @ViewBuilder var lead: () -> Lead
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: House.Space.md) {
                lead()
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: House.Space.sm) {
                        Text(title).font(House.Face.text(House.Face.body, .medium)).foregroundStyle(House.Ink.selected).lineLimit(1)
                        if let status, status != .done { StatusLabel(status: status) }
                    }
                    if !line.isEmpty { Text(line).font(.quietLine).foregroundStyle(House.Ink.quiet).lineLimit(1) }
                }
                Spacer(minLength: House.Space.sm)
                Text(trailing).font(.quietLine).foregroundStyle(House.Ink.quiet).lineLimit(1).fixedSize()
            }
            .padding(.horizontal, House.Row.inset)
            .padding(.vertical, House.Space.xs + 2)
            .frame(minHeight: House.Row.height)
            .background(HousePill(hot: hovered, selected: false))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .animation(House.Motion.hover, value: hovered)
    }
}

/// The picture at the head of a row, or the kind's glyph where there is none.
struct RowPicture: View {
    let url: URL?
    let symbol: String

    var body: some View {
        Group {
            if let url { FileImage(url: url, maxPixel: 300).aspectRatio(contentMode: .fill) }
            else { House.Ink.tagFill.overlay { HouseIcon(name: symbol) } }
        }
        .frame(width: 66, height: 44)
        .clipShape(RoundedRectangle(cornerRadius: House.Radius.row, style: .continuous))
    }
}

/// A box to tick over a drawing or a model: what is shown.
struct ShownMenu: View {
    let options: [(title: String, isOn: Binding<Bool>)]

    var body: some View {
        HouseChoice(title: "Shown") { ForEach(options.indices, id: \.self) { i in Toggle(options[i].title, isOn: options[i].isOn) } }
    }
}

/// A line of a form with a choice among a few: what is chosen as a word, the others behind it.
struct ChoiceLine<Value: Hashable>: View {
    let label: String
    @Binding var value: Value
    let options: [(Value, String)]

    init(_ label: String, _ value: Binding<Value>, _ options: [(Value, String)]) { self.label = label; _value = value; self.options = options }

    var body: some View {
        HouseFormLine(label) {
            HouseChoice(title: options.first { $0.0 == value }?.1 ?? "Choose") {
                Picker(label, selection: $value) { ForEach(options.indices, id: \.self) { i in Text(options[i].1).tag(options[i].0) } }
                    .pickerStyle(.inline).labelsHidden()
            }
        }
    }
}

/// Notes kept on something, saved as you leave them.
struct NotesField: View {
    let kept: String
    let save: (String) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: House.Radius.row, style: .continuous)
        TextField("Write a note", text: $text, axis: .vertical)
            .textFieldStyle(.plain).font(.line).foregroundStyle(House.Ink.selected).lineLimit(2...12)
            .focused($focused)
            .padding(House.Space.sm + 2)
            .overlay(shape.strokeBorder(focused ? House.Ink.edge : House.Ink.hairline))
            .onAppear { text = kept }
            .onChange(of: kept) { old, new in if text == old { text = new } }
            .onChange(of: focused) { _, now in if !now, text != kept { save(text) } }
            .onDisappear { if text != kept { save(text) } }
    }
}

extension View {
    /// Wider than the column, for what needs the room (a model, a plan), and centred on it still.
    func wide(_ m: HousePageMetrics, _ most: CGFloat = 1100) -> some View {
        let w = max(m.column, min(m.pane, most))
        return frame(width: w).padding(.horizontal, -(w - m.column) / 2)
    }

    /// The question before something goes to the Trash.
    func trashQuestion<Item>(_ item: Binding<Item?>, name: @escaping (Item) -> String, says: @escaping (Item) -> String, delete: @escaping (Item) -> Void) -> some View {
        confirmationDialog("Move \(item.wrappedValue.map(name) ?? "it") to the Trash?",
                           isPresented: Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } }), presenting: item.wrappedValue) { i in
            Button("Move to Trash", role: .destructive) { delete(i) }
        } message: { i in Text(says(i)) }
    }
}
