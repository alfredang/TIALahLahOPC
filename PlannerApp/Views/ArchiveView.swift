import SwiftUI
import SwiftData

/// Completed items auto-archive here. Users can restore (uncheck) or delete them.
struct ArchiveView: View {
    #if os(iOS)
    @Environment(\.dismiss) private var dismiss
    #endif
    @Environment(\.modelContext) private var context

    @Query(
        filter: #Predicate<PlannerItem> { $0.isArchived },
        sort: \PlannerItem.completedAt,
        order: .reverse
    )
    private var archived: [PlannerItem]

    var body: some View {
        #if os(macOS)
        content.llPage("Archive", subtitle: archived.isEmpty ? "" : "\(archived.count) item\(archived.count == 1 ? "" : "s")") {
            if !archived.isEmpty { Button("Clear") { confirmingClear = true }.llButton() }
        }
        .confirmationDialog("Delete everything in the archive?", isPresented: $confirmingClear, titleVisibility: .visible) {
            Button("Delete \(archived.count) item\(archived.count == 1 ? "" : "s")", role: .destructive) { clearAll() }
        } message: { Text("They are removed on all your Apple devices. This cannot be undone.") }
        #else
        NavigationStack { content }
        #endif
    }

    #if os(macOS)
    @State private var confirmingClear = false
    #endif

    private var content: some View {
            Group {
                if archived.isEmpty {
                    ContentUnavailableView(
                        "Archive is empty",
                        systemImage: "archivebox",
                        description: Text("When you check off a to-do or appointment, it’s archived here automatically.")
                    )
                } else {
                    List {
                        Group {
                            ForEach(archived) { item in
                                ItemRow(item: item) {
                                    withAnimation { item.toggleDone() }   // unchecking restores to the active list
                                }
                            }
                            .onDelete(perform: delete)
                        }
                        .listRowBackground(Theme.card)
                    }
                    .scrollContentBackground(.hidden)
                    .background(Theme.bg)
                }
            }
            #if os(iOS)
            .navigationTitle("Archive")
            // On the iPhone and iPad this page opens as a sheet from the More menu.
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
            }
            .toolbar {
                if !archived.isEmpty {
                    ToolbarItem(placement: .primaryAction) {
                        Button(role: .destructive) { clearAll() } label: {
                            Text("Clear")
                        }
                    }
                }
            }
            #endif
    }

    private func delete(at offsets: IndexSet) {
        for index in offsets { context.delete(archived[index]) }
    }

    private func clearAll() {
        for item in archived { context.delete(item) }
    }
}

#Preview {
    ArchiveView()
        .modelContainer(for: PlannerItem.self, inMemory: true)
}
