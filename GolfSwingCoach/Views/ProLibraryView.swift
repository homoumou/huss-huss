import PhotosUI
import SwiftUI

/// The pro swings you imported. Pick one to compare with (from Replay), or
/// manage them (from Swings): import, rename, choose the swing, mark by hand, delete.
struct ProLibraryView: View {
    /// Your swing's camera angle: pros filmed the same way are listed first.
    var myAngle: CameraAngle?
    /// Set when choosing a pro to compare with.
    var onPick: ((ProReference) -> Void)?

    @AppStorage("coachLanguage") private var language: CoachLanguage = .en
    @StateObject private var importer = VideoImporter()
    @State private var pros: [ProReference] = []
    @State private var picked: PhotosPickerItem?
    /// Waiting for a name before the import starts.
    @State private var pendingItem: PhotosPickerItem?
    @State private var newName = ""
    @State private var newHandedness: Handedness = .right
    @State private var renaming: ProReference?
    @State private var marking: ProReference?
    @State private var toDelete: ProReference?

    private var L: Loc { Loc(lang: language) }

    private var sameAngle: [ProReference] { pros.filter { myAngle != nil && $0.analysis?.angle == myAngle } }
    private var others: [ProReference] { pros.filter { !(myAngle != nil && $0.analysis?.angle == myAngle) } }

    var body: some View {
        List {
            if !sameAngle.isEmpty {
                Section(L("Same angle as your swing", "和你同一个拍摄角度")) {
                    ForEach(sameAngle) { row($0) }
                }
            }
            if !others.isEmpty {
                Section(myAngle == nil || sameAngle.isEmpty ? "" : L("Other angles", "其他角度")) {
                    ForEach(others) { row($0) }
                }
            }
            if !pros.isEmpty {
                Section {} footer: { footer }
            }
        }
        .overlay {
            if let progress = importer.progress {
                VStack(spacing: 12) {
                    ProgressView(value: progress)
                    Text(L("Finding the swing… \(Int(progress * 100))%", "正在找挥杆… \(Int(progress * 100))%"))
                        .font(.footnote)
                }
                .card(padding: 24)
                .padding(40)
            } else if pros.isEmpty {
                ContentUnavailableView {
                    Label(L("No pro swings yet", "还没有职业挥杆"), systemImage: "person.2")
                } description: {
                    footer
                } actions: {
                    PhotosPicker(selection: $picked, matching: .videos) { Text(L("Import a pro swing", "导入职业挥杆")) }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
        .navigationTitle(L("Pro swings", "职业挥杆"))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                PhotosPicker(selection: $picked, matching: .videos) {
                    Label(L("Import", "导入"), systemImage: "plus")
                }
                .disabled(importer.progress != nil)
            }
        }
        .navigationDestination(item: $marking) { pro in
            ProMarkView(pro: pro) { reload() }
        }
        .onChange(of: marking) { _, pro in if pro == nil { reload() } }
        .onChange(of: picked) { _, item in
            guard let item else { return }
            picked = nil
            newName = ""
            pendingItem = item
        }
        .sheet(isPresented: Binding(get: { pendingItem != nil }, set: { if !$0 { pendingItem = nil } })) {
            nameSheet
        }
        .alert(L("Rename", "重命名"), isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField(L("Name", "名字"), text: $newName)
            Button(L("Save", "保存")) {
                if var pro = renaming, !newName.trimmingCharacters(in: .whitespaces).isEmpty {
                    pro.info.name = newName.trimmingCharacters(in: .whitespaces)
                    pro.save()
                    reload()
                }
                renaming = nil
            }
            Button(L("Cancel", "取消"), role: .cancel) { renaming = nil }
        }
        .confirmationDialog(L("Delete this pro swing?", "删除这个职业挥杆？"),
                            isPresented: Binding(get: { toDelete != nil }, set: { if !$0 { toDelete = nil } }),
                            titleVisibility: .visible) {
            Button(L("Delete", "删除"), role: .destructive) {
                toDelete?.delete()
                toDelete = nil
                reload()
            }
            Button(L("Cancel", "取消"), role: .cancel) { toDelete = nil }
        }
        .alert(L("Import failed", "导入失败"),
               isPresented: Binding(get: { importer.errorMessage != nil },
                                    set: { if !$0 { importer.errorMessage = nil } })) {
            Button(L("OK", "好"), role: .cancel) {}
        } message: {
            Text(importer.errorMessage ?? "")
        }
        .onAppear(perform: reload)
        .preferredColorScheme(.dark)
    }

    private var footer: Text {
        Text(L("Import a pro's swing video from Photos — a screen recording from a social app works. Film your own from the same angle (behind or face-on) for the best comparison. Videos stay on this phone.",
               "从相册导入职业球员的挥杆视频，社交 App 的录屏也可以。你的视频最好和它同一个角度（身后或正面）。视频只保存在这台手机上。"))
    }

    private var nameSheet: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(L("e.g. Nelly Korda", "比如：Nelly Korda"), text: $newName)
                } header: {
                    Text(L("Whose swing is it?", "这是谁的挥杆？"))
                }
                Section {
                    Picker(L("Golfer", "球手"), selection: $newHandedness) {
                        Text(L("Right-handed", "右手")).tag(Handedness.right)
                        Text(L("Left-handed", "左手")).tag(Handedness.left)
                    }
                    .pickerStyle(.segmented)
                }
            }
            .navigationTitle(L("Import pro swing", "导入职业挥杆"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("Cancel", "取消")) { pendingItem = nil }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Import", "导入")) { startImport() }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func startImport() {
        guard let item = pendingItem else { return }
        pendingItem = nil
        let name = newName.trimmingCharacters(in: .whitespaces)
        Task {
            guard let pro = await importer.runPro(item, name: name.isEmpty ? L("Pro", "职业球员") : name,
                                                  handedness: newHandedness) else { return }
            reload()
            // Nothing found: mark it by hand.
            if pro.analysis == nil { marking = pro }
        }
    }

    private func reload() { pros = ProReference.all() }

    // MARK: Row

    private func row(_ pro: ProReference) -> some View {
        let analyses = pro.recording.loadAnalyses()
        let a = analyses.indices.contains(pro.info.swing) ? analyses[pro.info.swing] : analyses.first
        return Button {
            if a == nil || onPick == nil { marking = pro } else { onPick?(pro) }
        } label: {
            HStack(spacing: 12) {
                VideoThumbnail(url: pro.recording.videoURL, time: a?.mark(.p4)?.time)
                    .frame(width: 52, height: 70)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 5) {
                    Text(pro.info.name).font(.body.weight(.semibold)).foregroundStyle(.primary)
                    if let a {
                        HStack(spacing: 6) {
                            Chip(text: a.angle.name(language))
                            if let tempo = a.tempo { Chip(text: String(format: "%.1f:1", tempo)) }
                            if analyses.count > 1 {
                                Chip(text: L("Swing \(pro.info.swing + 1) of \(analyses.count)",
                                             "第 \(pro.info.swing + 1)/\(analyses.count) 杆"))
                            }
                        }
                    } else {
                        Label(L("No swing found · tap to mark it", "没找到挥杆 · 点这里手动标记"),
                              systemImage: "hand.tap")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
                Spacer(minLength: 0)
                if onPick != nil, a != nil {
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu { menu(pro, count: analyses.count) }
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) { toDelete = pro } label: { Label(L("Delete", "删除"), systemImage: "trash") }
        }
    }

    @ViewBuilder private func menu(_ pro: ProReference, count: Int) -> some View {
        Button {
            newName = pro.info.name
            renaming = pro
        } label: { Label(L("Rename", "重命名"), systemImage: "pencil") }
        if count > 1 {
            Picker(selection: Binding(get: { pro.info.swing }, set: { swing in
                var copy = pro
                copy.info.swing = swing
                copy.save()
                reload()
            })) {
                ForEach(0..<count, id: \.self) { Text(L("Swing \($0 + 1)", "第 \($0 + 1) 杆")).tag($0) }
            } label: { Label(L("Which swing", "用哪一杆"), systemImage: "list.number") }
        }
        Button { marking = pro } label: { Label(L("Check or mark positions", "查看 / 手动标记位置"), systemImage: "flag") }
        Button(role: .destructive) { toDelete = pro } label: { Label(L("Delete", "删除"), systemImage: "trash") }
    }
}
