import SwiftUI
import UniformTypeIdentifiers

struct TrackpadDropzoneView: View {
    @EnvironmentObject var api: KixouAPI
    @State private var lastDrag: CGSize = .zero
    @State private var showImporter = false

    var body: some View {
        List {
            Section("Trackpad tactile") {
                RoundedRectangle(cornerRadius: 14)
                    .fill(Color.secondary.opacity(0.18))
                    .frame(height: 170)
                    .overlay(
                        VStack(spacing: 6) {
                            Image(systemName: "hand.draw.fill").font(.title2)
                            Text("Glisser pour bouger la souris").font(.caption).foregroundStyle(.secondary)
                        }
                    )
                    .gesture(
                        DragGesture()
                            .onChanged { value in
                                let dx = Int((value.translation.width - lastDrag.width) * 1.8)
                                let dy = Int((value.translation.height - lastDrag.height) * 1.8)
                                lastDrag = value.translation
                                if dx != 0 || dy != 0 {
                                    Task { await api.moveMouse(dx: dx, dy: dy) }
                                }
                            }
                            .onEnded { _ in lastDrag = .zero }
                    )

                HStack {
                    Button("Clic Gauche") { Task { await api.clickMouse(button: "left") } }
                        .buttonStyle(.borderedProminent)
                    Spacer()
                    Button("Scroll ↑") { Task { await api.scrollMouse(amount: 120) } }
                        .buttonStyle(.bordered)
                    Button("Scroll ↓") { Task { await api.scrollMouse(amount: -120) } }
                        .buttonStyle(.bordered)
                    Spacer()
                    Button("Clic Droit") { Task { await api.clickMouse(button: "right") } }
                        .buttonStyle(.bordered)
                }
                .controlSize(.small)
            }

            Section("Dropzone (Transfert de fichiers)") {
                HStack {
                    Button("Envoyer un fichier") { showImporter = true }
                        .buttonStyle(.borderedProminent)
                    Spacer()
                    Button("Actualiser") { Task { await api.fetchDropzone() } }
                }
                ForEach(api.dropzoneFiles) { file in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(file.name).font(.subheadline)
                            if let sz = file.size_bytes {
                                Text("\(sz / 1024) Ko").font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Button("Ouvrir") { Task { await api.openDropzoneFile(file.name) } }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                }
                .onDelete { idx in
                    for i in idx {
                        let name = api.dropzoneFiles[i].name
                        Task { await api.deleteDropzoneFile(name) }
                    }
                }
            }
        }
        .navigationTitle("Trackpad & Fichiers")
        .task { await api.fetchDropzone() }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.item]) { result in
            if case .success(let url) = result {
                Task { await api.uploadDropzoneFile(fileURL: url) }
            }
        }
    }
}
