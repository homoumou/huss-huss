import AVFoundation
import PhotosUI
import SwiftUI

/// What one saved recording shows in the list.
private struct RecordingSummary {
    var swingCount = 0
    var angle: CameraAngle?
    var topFault: Finding?
    var handedness: Handedness = .right
    var tempo: Double?
    var mode: TrainingMode?
    /// Hand speed from the Apple Watch (m/s).
    var handSpeed: Double?
    /// Video time of the top of the first swing, for the thumbnail.
    var thumbnailTime: Double?
}

struct RecordingsView: View {
    @Binding var path: [Route]
    @AppStorage("handedness") private var handedness: Handedness = .right
    @AppStorage("coachLanguage") private var language: CoachLanguage = .en
    @AppStorage("cameraAngle") private var angleSetting: CameraAngleSetting = .auto
    @AppStorage("trainingMode") private var trainingMode: TrainingMode = .fullSwing
    @StateObject private var importer = VideoImporter()
    @State private var recordings: [Recording] = []
    @State private var summaries: [URL: RecordingSummary] = [:]
    @State private var picked: PhotosPickerItem?
    @State private var handSpeeds = HandSpeedLog()
    @State private var selecting = false
    @State private var selection = Set<URL>()
    /// Recordings waiting for "Delete?" to be confirmed.
    @State private var toDelete: [Recording] = []

    private var L: Loc { Loc(lang: language) }

    var body: some View {
        List(selection: $selection) {
            if !handSpeeds.entries.isEmpty, !selecting {
                HandSpeedTrend(log: handSpeeds, language: language)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 8, trailing: 0))
            }
            ForEach(recordings) { recording in
                NavigationLink(value: Route.replay(recording)) {
                    row(recording, summaries[recording.videoURL] ?? RecordingSummary())
                }
                .tag(recording.id)
                .listRowBackground(Color.white.opacity(0.06))
                // Swipe left to delete (a full swipe deletes at once, like Mail).
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    Button(role: .destructive) { delete([recording]) } label: {
                        Label(L("Delete", "删除"), systemImage: "trash")
                    }
                }
                .contextMenu {
                    Button(role: .destructive) { toDelete = [recording] } label: {
                        Label(L("Delete", "删除"), systemImage: "trash")
                    }
                }
            }
        }
        .environment(\.editMode, .constant(selecting ? .active : .inactive))
        .safeAreaInset(edge: .bottom) {
            if selecting { selectionBar }
        }
        .confirmationDialog(toDelete.count > 1 ? L("Delete \(toDelete.count) swings?", "删除 \(toDelete.count) 杆？")
                                               : L("Delete this swing?", "删除这一杆？"),
                            isPresented: Binding(get: { !toDelete.isEmpty }, set: { if !$0 { toDelete = [] } }),
                            titleVisibility: .visible) {
            Button(L("Delete", "删除"), role: .destructive) {
                delete(toDelete)
                toDelete = []
            }
            Button(L("Cancel", "取消"), role: .cancel) { toDelete = [] }
        } message: {
            Text(L("The videos and their analysis are removed from this phone. This can't be undone.",
                   "视频和分析会从手机上删除，无法恢复。"))
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background.ignoresSafeArea())
        .overlay {
            if let progress = importer.progress {
                VStack(spacing: 12) {
                    ProgressView(value: progress).tint(Theme.bright)
                    Text(L("Analysing video… \(Int(progress * 100))%", "正在分析视频… \(Int(progress * 100))%"))
                        .font(.footnote)
                }
                .card(padding: 24)
                .padding(40)
            } else if recordings.isEmpty {
                ContentUnavailableView {
                    Label(L("No swings yet", "还没有挥杆记录"), systemImage: "figure.golf")
                } description: {
                    Text(L("Stand at address in front of the camera and hit a shot, or analyse a video from Photos.",
                           "在相机前站好准备姿势挥一杆，或者从相册选一个视频来分析。"))
                } actions: {
                    PhotosPicker(selection: $picked, matching: .videos) {
                        Text(L("Analyse a video", "分析视频"))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.fairway)
                }
            }
        }
        .navigationTitle(L("Swings", "挥杆记录"))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                PhotosPicker(selection: $picked, matching: .videos) {
                    Label(L("Analyse video", "分析视频"), systemImage: "square.and.arrow.down")
                }
                .disabled(importer.progress != nil || selecting)
            }
            if !recordings.isEmpty || selecting {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(selecting ? L("Done", "完成") : L("Select", "选择")) {
                        selecting.toggle()
                        selection = []
                    }
                }
            }
        }
        .navigationBarBackButtonHidden(selecting)
        .toolbar(.visible, for: .navigationBar)
        .toolbarBackground(Theme.deep, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .onChange(of: picked) { _, item in
            guard let item else { return }
            picked = nil
            Task {
                if let recording = await importer.run(item, handedness: handedness, angleSetting: angleSetting,
                                                            mode: trainingMode) {
                    reload()
                    path.append(.replay(recording))
                }
            }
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

    /// Select all, and delete the selected swings.
    private var selectionBar: some View {
        HStack {
            Button(selection.count == recordings.count ? L("Select none", "全不选") : L("Select all", "全选")) {
                selection = selection.count == recordings.count ? [] : Set(recordings.map(\.id))
            }
            Spacer()
            Button(role: .destructive) {
                toDelete = recordings.filter { selection.contains($0.id) }
            } label: {
                Label(selection.isEmpty ? L("Delete", "删除") : L("Delete \(selection.count)", "删除 \(selection.count) 杆"),
                      systemImage: "trash")
            }
            .tint(Theme.major)
            .disabled(selection.isEmpty)
        }
        .font(.body.weight(.semibold))
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(.ultraThinMaterial)
    }

    private func delete(_ items: [Recording]) {
        let gone = Set(items.map(\.id))
        items.forEach { $0.delete() }
        withAnimation {
            recordings.removeAll { gone.contains($0.id) }
            selection.subtract(gone)
        }
        for id in gone { summaries[id] = nil }
        if recordings.isEmpty { selecting = false }
    }

    private func row(_ recording: Recording, _ s: RecordingSummary) -> some View {
        HStack(spacing: 12) {
            VideoThumbnail(url: recording.videoURL, time: s.thumbnailTime)
                .frame(width: 52, height: 70)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 5) {
                Text(recording.date, format: .dateTime.day().month().hour().minute())
                    .font(.caption)
                    .foregroundStyle(.secondary)
                headline(s)
                HStack(spacing: 6) {
                    if let mode = s.mode { Chip(text: mode.short(language), color: Theme.accent.opacity(0.35)) }
                    if let angle = s.angle { Chip(text: angle.name(language)) }
                    if let tempo = s.tempo, s.mode == nil { Chip(text: String(format: "%.1f:1", tempo)) }
                    if let speed = s.handSpeed { Chip(text: L("Hands ", "手速 ") + SpeedUnit.text(speed, language)) }
                    if s.swingCount > 1 { Chip(text: L("\(s.swingCount) swings", "\(s.swingCount) 杆")) }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func headline(_ s: RecordingSummary) -> some View {
        let (text, color): (String, Color)
        if s.swingCount == 0 {
            (text, color) = (L("No swing found", "没有找到挥杆"), .secondary)
        } else if let fault = s.topFault {
            (text, color) = (Phrases.checkName(fault.check, s.handedness, language), Theme.color(fault.severity))
        } else {
            (text, color) = (L("Good swing", "好球"), Theme.bright)
        }
        return HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(text).font(.subheadline.weight(.semibold)).lineLimit(1)
        }
    }

    private func reload() {
        recordings = Recording.all()
        handSpeeds = HandSpeedLog.load()
        summaries = Dictionary(uniqueKeysWithValues: recordings.map { ($0.videoURL, summary(for: $0)) })
    }

    private func summary(for recording: Recording) -> RecordingSummary {
        let analyses = recording.loadAnalyses()
        guard let first = analyses.first else { return RecordingSummary() }
        return RecordingSummary(
            swingCount: analyses.count, angle: first.angle,
            topFault: FeedbackPlanner.rankedFaults(first, enabled: CheckID.defaultEnabled).first,
            handedness: first.handedness, tempo: first.tempo, mode: first.mode,
            handSpeed: handSpeeds.speed(for: first.id),
            thumbnailTime: first.mark(.p4)?.time ?? first.startTime)
    }
}

/// One frame of a video, loaded in the background.
struct VideoThumbnail: View {
    let url: URL
    let time: Double?
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Rectangle().fill(Theme.green.opacity(0.5))
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "figure.golf").foregroundStyle(.white.opacity(0.5))
            }
        }
        .task(id: url) {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 200, height: 200)
            let at = CMTime(seconds: max(0, time ?? 0), preferredTimescale: 600)
            if let (cg, _) = try? await generator.image(at: at) { image = UIImage(cgImage: cg) }
        }
    }
}
