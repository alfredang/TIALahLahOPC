import SwiftUI

/// Company ▸ CEO Notes (spec section 25): the CEO's own sticky notes on a board. Never read by an agent.
/// The planner's researched ideas are the second look of the page.
struct WFNotesPage<Ideas: View>: View {
    @AppStorage("ceoNotes.look") private var look = "board"
    @ViewBuilder var ideas: () -> Ideas

    var body: some View {
        VStack(spacing: 0) {
            LLPageHeader(title: "CEO Notes") {
                LLSegmented(options: [("board", "Board"), ("ideas", "Researched ideas")], selection: $look)
                    .accessibilityIdentifier("ceoNotes.look")
            }
            if look == "ideas" { ideas() } else { WFNotesBoard() }
        }
        .background(Theme.bg)
    }

    /// Whether the researched ideas show, which have the planner's search field and capture bar.
    static var showsIdeas: Bool { UserDefaults.standard.string(forKey: "ceoNotes.look") == "ideas" }
}

struct WFNotesBoard: View {
    @Environment(Workforce.self) private var workforce
    @State private var query = ""
    /// The note that moves, and how far it has moved.
    @State private var moving: (id: String, by: CGSize)?
    @State private var removed: WFCEONote?
    @FocusState private var focus: String?

    private var store: WorkforceStore { workforce.store }

    var body: some View {
        let doc = store.doc, places = doc.notePlaces
        let word = query.trimmingCharacters(in: .whitespaces).lowercased()
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Button("Add note", action: add).llButton(prominent: true).accessibilityIdentifier("ceoNotes.add")
                    .disabled(doc.ceoNotes.count >= WFCEONote.limit)
                HStack(spacing: 6) {
                    LLIcon("search", size: 13).foregroundStyle(LL.muted)
                    TextField("Search notes", text: $query).textFieldStyle(.plain).font(.ll(size: 13))
                }
                .padding(.horizontal, 10).frame(width: 240, height: 30)
                .background(LL.panel, in: RoundedRectangle(cornerRadius: 9)).overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(LL.hairline))
                Text("Your own notes. No agent reads them.").font(.ll(size: 13)).foregroundStyle(LL.muted)
                Spacer(minLength: 0)
                if let removed {
                    Button("Undo delete") { store.setNotes([removed] + store.doc.ceoNotes); self.removed = nil }.llButton()
                        .task(id: removed.id) { try? await Task.sleep(for: .seconds(6)); self.removed = nil }
                }
            }
            if doc.ceoNotes.isEmpty {
                Text("No notes yet. Add one for a thought, an idea or a reminder that is not a task yet.").foregroundStyle(LL.muted)
                Spacer(minLength: 0)
            } else {
                let width = (places.values.map(\.x).max() ?? 0) + WFCEONote.width + 40
                let height = (places.values.map(\.y).max() ?? 0) + WFCEONote.height + 40
                GeometryReader { area in
                ScrollView([.horizontal, .vertical]) {
                    ZStack(alignment: .topLeading) {
                        Color.clear.frame(width: width, height: height)
                        // The first of the list is on top.
                        ForEach(doc.ceoNotes.reversed()) { note in
                            let place = places[note.id] ?? (20, 20), moved = moving?.id == note.id ? moving!.by : .zero
                            WFNoteCard(note: note, focus: $focus,
                                       change: { change(note.id, $0) },
                                       delete: { removed = note; store.setNotes(store.doc.ceoNotes.filter { $0.id != note.id }) },
                                       drag: { moving = (note.id, $0) },
                                       drop: { drop(note.id, from: place, by: $0) })
                                .opacity(word.isEmpty || note.text.lowercased().contains(word) ? 1 : 0.25)
                                .offset(x: place.x + moved.width, y: place.y + moved.height)
                                .zIndex(moving?.id == note.id ? 1 : 0)
                        }
                    }
                    // As large as the page at least, or the notes would stand in its middle.
                    .frame(width: max(width, area.size.width), height: max(height, area.size.height), alignment: .topLeading)
                }
                }
                .background(LL.panel, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(LL.hairline))
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityIdentifier("ceoNotes.board")
    }

    private func add() {
        var note = WFCEONote()
        (note.x, note.y) = (store.doc.freeNotePlace.x, store.doc.freeNotePlace.y)
        store.setNotes([note] + store.doc.ceoNotes)
        focus = note.id
    }

    private func change(_ id: String, _ change: (inout WFCEONote) -> Void) {
        var notes = store.doc.ceoNotes
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        change(&notes[index])
        store.setNotes(notes)
    }

    /// Puts the note down where it was let go, above the others.
    private func drop(_ id: String, from place: (x: Double, y: Double), by: CGSize) {
        var notes = store.doc.ceoNotes
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        var note = notes.remove(at: index)
        (note.x, note.y) = (max(0, place.x + by.width), max(0, place.y + by.height))
        store.setNotes([note] + notes)
        moving = nil
    }
}

private struct WFNoteCard: View {
    var note: WFCEONote
    var focus: FocusState<String?>.Binding
    var change: ((inout WFCEONote) -> Void) -> Void
    var delete: () -> Void
    var drag: (CGSize) -> Void
    var drop: (CGSize) -> Void
    @State private var text = ""
    @State private var over = false

    private static let ink = Color(red: 0.11, green: 0.11, blue: 0.13)

    var body: some View {
        VStack(spacing: 0) {
            // The strip the note is moved by.
            Rectangle().fill(.black.opacity(0.08)).frame(height: 20)
                .overlay { Image(systemName: "line.3.horizontal").font(.system(size: 11, weight: .semibold)).foregroundStyle(Self.ink.opacity(0.45)) }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global).onChanged { drag($0.translation) }.onEnded { drop($0.translation) })
                .help("Drag to move this note")
            TextEditor(text: $text)
                .font(.ll(size: 13.5)).foregroundStyle(Self.ink).scrollContentBackground(.hidden)
                .focused(focus, equals: note.id)
                .padding(.horizontal, 6).padding(.top, 4)
                .onChange(of: text) { _, new in
                    let cut = String(new.prefix(WFCEONote.textLimit))
                    if cut != note.text { change { $0.text = cut } }
                }
                .accessibilityLabel("Note")
            HStack(spacing: 5) {
                ForEach(WFCEONote.colours, id: \.name) { colour in
                    Button { change { $0.color = colour.name } } label: {
                        Circle().fill(Color(hex: colour.hex)).frame(width: 14, height: 14)
                            .overlay(Circle().strokeBorder(Self.ink.opacity(note.color == colour.name ? 0.9 : 0.3), lineWidth: note.color == colour.name ? 2 : 1))
                    }
                    .buttonStyle(.plain).help(colour.name.capitalized).accessibilityLabel("Make it \(colour.name)")
                }
                Spacer(minLength: 0)
                Button {
                    UserDefaults.standard.set(note.text, forKey: "workforce.composer.draft")
                    MacCommands.shared.page = .work
                } label: { LLIcon("list-checks", size: 14).foregroundStyle(Self.ink) }
                    .buttonStyle(.plain).help("Make it a task").accessibilityLabel("Make it a task")
                    .disabled(note.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button(action: delete) { LLIcon("trash-2", size: 14).foregroundStyle(Self.ink) }
                    .buttonStyle(.plain).help("Delete this note").accessibilityLabel("Delete this note")
            }
            .padding(.horizontal, 8).frame(height: 26)
            .opacity(over || focus.wrappedValue == note.id ? 1 : 0)
        }
        .frame(width: WFCEONote.width, height: WFCEONote.height)
        .background(Color(hex: note.hex))
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .shadow(color: .black.opacity(0.22), radius: 5, y: 3)
        .onHover { over = $0 }
        .onAppear { text = note.text }
        .onChange(of: note.text) { _, new in if new != text { text = new } }
    }
}

private extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}
