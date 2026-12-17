import SwiftUI
import UniformTypeIdentifiers

@MainActor public struct AndroidImageLibraryView: View {
    private let catalog: AndroidImageCatalog
    @Environment(\.dismiss) private var dismiss
    @State private var records: [AndroidImageRecord] = []
    @State private var role: AndroidImageRole = .boot
    @State private var picker = false
    @State private var busy = false
    @State private var skipped = 0
    @State private var error: String?
    @State private var verified: UUID?
    @State private var deletion: AndroidImageRecord?
    @State private var work: Task<Void, Never>?
    public init(catalog: AndroidImageCatalog) { self.catalog = catalog }
    public var body: some View {
        NavigationStack {
            List {
                Section("Import Android image") {
                    Picker("Partition role", selection: $role) {
                        ForEach(AndroidImageRole.allCases) { Text($0.label).tag($0) }
                    }.disabled(busy)
                    Button { picker = true } label: { Label("Choose image", systemImage: "square.and.arrow.down") }
                        .disabled(busy)
                    Text("Images are copied into private storage. Structural checks and SHA-256 do not verify Android signatures or make an image bootable.")
                        .font(.caption).foregroundStyle(.secondary)
                    if busy {
                        HStack {
                            ProgressView()
                            Text("Processing image…")
                            Spacer()
                            Button("Cancel", role: .cancel) { work?.cancel() }
                        }
                    }
                    if let error { Text(error).foregroundStyle(.red) }
                }
                Section("Imported images") {
                    if records.isEmpty {
                        Text("No Android images").foregroundStyle(.secondary)
                    }
                    ForEach(records) { r in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(r.originalName).font(.headline).lineLimit(2)
                                Spacer()
                                Text(r.role.label).font(.caption.monospaced())
                            }
                            Text(r.format.label).font(.subheadline).foregroundStyle(.secondary)
                            Text("Stored: \(bytes(r.fileBytes)) · Logical: \(bytes(r.logicalBytes))")
                                .font(.caption)
                            Text(r.sha256).font(.caption.monospaced()).textSelection(.enabled)
                                .foregroundStyle(.secondary).lineLimit(2)
                            if r.signaturePresent || r.checksumPresent {
                                Text("Embedded integrity data present — not verified")
                                    .font(.caption).foregroundStyle(.orange)
                            }
                            Button {
                                begin {
                                    try await catalog.verify(r.id)
                                    verified = r.id
                                }
                            } label: { Label(verified == r.id ? "Digest matched" : "Verify stored SHA-256",
                                             systemImage: verified == r.id ? "checkmark.circle" : "checkmark.shield") }
                            .disabled(busy)
                        }.padding(.vertical, 6)
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button(role: .destructive) { deletion = r } label: {
                                    Label("Remove copy", systemImage: "trash")
                                }.disabled(busy)
                            }
                    }
                    if skipped > 0 {
                        Text("\(skipped) invalid catalog entries skipped").foregroundStyle(.orange)
                    }
                }
            }.navigationTitle("Android images")
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.disabled(busy) }
                }
        }
        .interactiveDismissDisabled(busy)
        .alert("Remove imported copy?", isPresented: Binding(
            get: { deletion != nil }, set: { if !$0 { deletion = nil } }
        ), presenting: deletion) { record in
            Button("Cancel", role: .cancel) { deletion = nil }
            Button("Remove", role: .destructive) {
                deletion = nil
                begin {
                    try await catalog.remove(record.id)
                    await reload()
                }
            }
        } message: { record in
            Text("Remove the private copy of \(record.originalName)? The selected source file is not changed.")
        }
        .task { await reload() }
        .fileImporter(isPresented: $picker, allowedContentTypes: [.data], allowsMultipleSelection: false) { result in
            do {
                guard let url = try result.get().first else { return }
                let chosen = role
                begin {
                    _ = try await catalog.importImage(url, role: chosen)
                    await reload()
                }
            } catch { self.error = String(describing: error) }
        }
    }
    private func bytes(_ n: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(clamping: n), countStyle: .file)
    }
    private func reload() async {
        do { let list = try await catalog.list(); records = list.records; skipped = list.skipped }
        catch { self.error = String(describing: error) }
    }
    private func begin(_ body: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true; error = nil; verified = nil
        work = Task {
            defer { busy = false; work = nil }
            do { try await body() }
            catch is CancellationError { error = "Operation cancelled." }
            catch { self.error = error.localizedDescription }
        }
    }
}
