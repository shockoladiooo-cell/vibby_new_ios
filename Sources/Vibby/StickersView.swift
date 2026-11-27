import SwiftUI
import PhotosUI

/// Вкладка «Стикеры»: мои наборы, создание, добавление по ID, загрузка картинок.
struct StickersView: View {
    @ObservedObject var st = Stickers.shared
    @State private var newName = ""
    @State private var addId = ""
    @State private var err = ""
    @State private var busy = false

    var body: some View {
        NavigationView {
            ZStack {
                Aurora()
                ScrollView {
                    VStack(spacing: 14) {
                        VStack(spacing: 10) {
                            HStack {
                                VField(icon: "plus.square", placeholder: "Название нового набора", text: $newName, caps: true)
                                Button { Task { await create() } } label: { Image(systemName: "plus.circle.fill").font(.title2) }
                                    .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty || busy)
                            }
                            HStack {
                                VField(icon: "number", placeholder: "ID набора, чтобы добавить", text: $addId)
                                Button { Task { await add() } } label: { Image(systemName: "square.and.arrow.down").font(.title3) }
                                    .disabled(addId.trimmingCharacters(in: .whitespaces).isEmpty || busy)
                            }
                            if !err.isEmpty { Text(err).font(.footnote).foregroundStyle(.red) }
                        }.padding(14).glass(22)

                        ForEach(st.mine, id: \.self) { id in PackCard(id: id) }
                        if st.mine.isEmpty {
                            Text("У вас пока нет наборов").foregroundStyle(.secondary).padding(.top, 30)
                        }
                    }.padding(16)
                }
            }
            .navigationTitle("Стикеры")
        }
        .navigationViewStyle(.stack)
        .task { st.start() }
    }

    func create() async {
        busy = true; defer { busy = false }
        do { _ = try await st.create(newName.trimmingCharacters(in: .whitespaces)); newName = ""; err = "" }
        catch { err = error.localizedDescription }
    }

    func add() async {
        busy = true; defer { busy = false }
        do { try await st.add(addId); addId = ""; err = "" } catch { err = error.localizedDescription }
    }
}

private struct PackCard: View {
    let id: String
    @ObservedObject var st = Stickers.shared
    @State private var err = ""
    @State private var uploading = false
    @State private var confirm = false

    private var mineOwned: Bool { st.packs[id]?.s("owner") == Api.shared.uid }

    private func upload(_ list: [Data]) {
        Task {
            uploading = true; defer { uploading = false }
            for d in list {
                do {
                    try await st.addImage(id, d)
                    err = ""
                } catch { err = error.localizedDescription }
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading) {
                    Text(st.name(id)).font(.headline)
                    Text("\(st.items(id).count) шт. · ID \(id)").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Button { UIPasteboard.general.string = id } label: { Image(systemName: "doc.on.doc") }
                if mineOwned {
                    PhotoPickerButton(limit: 10, onPicked: { datas in upload(datas) }) {
                        if uploading { ProgressView() } else { Image(systemName: "plus.square.on.square") }
                    }
                }
                Button(role: .destructive) { confirm = true } label: { Image(systemName: "trash") }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 5), spacing: 6) {
                ForEach(Array(st.items(id).enumerated()), id: \.offset) { _, it in
                    FileImage(sfid: it.s("id"), px: 200, fit: true).frame(height: 58)
                }
            }
            if !err.isEmpty { Text(err).font(.footnote).foregroundStyle(.red) }
        }
        .padding(14).glass(22)
        .confirmationDialog(mineOwned ? "Удалить набор для всех?" : "Убрать набор из моих?", isPresented: $confirm, titleVisibility: .visible) {
            Button(mineOwned ? "Удалить" : "Убрать", role: .destructive) {
                Task { if mineOwned { await st.deletePack(id) } else { await st.remove(id) } }
            }
        }
    }
}
