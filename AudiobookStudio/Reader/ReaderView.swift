import AudiobookStudioCore
import SwiftUI

struct ReaderView: View {
    let bookID: UUID
    @EnvironmentObject private var library: LibraryModel
    @State private var loaded: LoadedBook?
    @State private var loadError: String?

    var body: some View {
        Group {
            if let loaded {
                ReaderScreen(book: loaded, resume: library.repository.resumeStore) {
                    library.reload()
                }
            } else if let loadError {
                ContentUnavailableView(
                    "Can't open this book",
                    systemImage: "book.closed",
                    description: Text(loadError)
                )
            } else {
                ProgressView("Opening…")
            }
        }
        .onAppear(perform: openIfNeeded)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func openIfNeeded() {
        guard loaded == nil, loadError == nil else { return }
        do {
            loaded = try library.repository.loadBook(id: bookID)
        } catch {
            loadError = error.localizedDescription
        }
    }
}

private struct ReaderScreen: View {
    @StateObject private var player: PlaybackController
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("readerFontSize") private var fontSize = 20.0
    @State private var followPlayback = true
    @State private var scrollRequest = 0
    @State private var resumeFollowTask: Task<Void, Never>?
    private let onLeave: () -> Void

    init(book: LoadedBook, resume: ResumeStore, onLeave: @escaping () -> Void) {
        _player = StateObject(wrappedValue: PlaybackController(book: book, resume: resume))
        self.onLeave = onLeave
    }

    var body: some View {
        let chapter = player.currentChapter
        let timeline = SegmentTimeline(segments: chapter?.segments ?? [])
        let active = timeline.segment(at: player.currentTime)
        let activeWord = active.flatMap { timeline.word(at: player.currentTime, in: $0) }
        let chapterText = ReadingText.chapterText(from: chapter?.paragraphs ?? [])

        VStack(alignment: .leading, spacing: 0) {
            speakerHeader(active?.speaker)
            ZStack(alignment: .bottom) {
                if chapterText.string.isEmpty {
                    ContentUnavailableView(
                        "No text in this chapter",
                        systemImage: "text.alignleft",
                        description: Text("Audio can still play.")
                    )
                } else {
                    ReaderTextView(
                        chapterID: chapter?.index ?? 0,
                        chapterText: chapterText,
                        activeSegmentID: active?.id,
                        activeWord: activeWord,
                        segmentWords: active?.words,
                        fontSize: CGFloat(fontSize),
                        isDark: colorScheme == .dark,
                        followPlayback: followPlayback,
                        scrollRequest: scrollRequest,
                        onTapSegment: { id in
                            player.seek(toSegmentID: id)
                            resumeFollow()
                        },
                        onUserScroll: pauseFollow
                    )
                }
                if !followPlayback {
                    Button(action: resumeFollow) {
                        Label("Jump back to current", systemImage: "location.fill")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                            .background(.ultraThickMaterial, in: Capsule())
                    }
                    .padding(.bottom, 12)
                    .accessibilityLabel("Jump back to current")
                }
            }
        }
        .background(Color(uiColor: .systemBackground))
        .navigationTitle(player.book.title)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                Button {
                    fontSize = max(16.0, fontSize - 2)
                } label: {
                    Text("A−")
                        .font(.headline)
                        .frame(minWidth: 32, minHeight: 44)
                }
                .accessibilityLabel("Smaller text")
                Button {
                    fontSize = min(34.0, fontSize + 2)
                } label: {
                    Text("A+")
                        .font(.headline)
                        .frame(minWidth: 32, minHeight: 44)
                }
                .accessibilityLabel("Larger text")
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            PlayerBar(player: player)
        }
        .onAppear { player.startSession() }
        .onDisappear {
            resumeFollowTask?.cancel()
            player.persistNow()
            onLeave()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active {
                player.persistNow()
            }
        }
        .alert(
            "Playback problem",
            isPresented: Binding(
                get: { player.playbackError != nil },
                set: { if !$0 { player.playbackError = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(player.playbackError ?? "")
        }
    }

    private func speakerHeader(_ speaker: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(speaker?.isEmpty == false ? speaker! : " ")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .accessibilityLabel(speaker.map { "Speaker \($0)" } ?? "Speaker")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 22)
        .padding(.top, 4)
        .padding(.bottom, 6)
    }

    private func pauseFollow() {
        followPlayback = false
        resumeFollowTask?.cancel()
        resumeFollowTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            guard !Task.isCancelled else { return }
            resumeFollow()
        }
    }

    private func resumeFollow() {
        followPlayback = true
        scrollRequest += 1
        resumeFollowTask?.cancel()
    }
}

private struct PlayerBar: View {
    @ObservedObject var player: PlaybackController
    @Environment(\.colorScheme) private var colorScheme
    @State private var scrubbing = false
    @State private var scrubValue = 0.0

    var body: some View {
        VStack(spacing: 8) {
            chapterMenu
            Slider(
                value: Binding(
                    get: { scrubbing ? scrubValue : player.currentTime },
                    set: { scrubValue = $0 }
                ),
                in: 0...max(player.duration, 0.1),
                onEditingChanged: { editing in
                    if editing {
                        scrubValue = player.currentTime
                        scrubbing = true
                    } else {
                        player.seek(to: scrubValue)
                        scrubbing = false
                    }
                }
            )
            .accessibilityLabel("Position in chapter")
            HStack {
                Text(formatClock(scrubbing ? scrubValue : player.currentTime))
                Spacer()
                if let sleep = sleepText {
                    Label(sleep, systemImage: "moon.fill")
                        .labelStyle(.titleAndIcon)
                        .lineLimit(1)
                }
                Spacer()
                Text(formatClock(player.duration))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)

            HStack(spacing: 6) {
                transportButton(
                    systemName: "backward.end.fill",
                    label: "Previous chapter",
                    enabled: player.canUsePreviousButton
                ) {
                    player.previousChapter()
                }
                Spacer(minLength: 0)
                transportButton(systemName: "gobackward.15", label: "Back 15 seconds", enabled: true) {
                    player.skip(by: -15)
                }
                Button {
                    player.togglePlay()
                } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 30, weight: .bold))
                        .foregroundStyle(colorScheme == .dark ? Color(red: 0.16, green: 0.08, blue: 0.05) : Color.white)
                        .frame(width: 76, height: 76)
                        .background(Color.accentColor, in: Circle())
                }
                .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
                transportButton(systemName: "goforward.30", label: "Forward 30 seconds", enabled: true) {
                    player.skip(by: 30)
                }
                Spacer(minLength: 0)
                transportButton(
                    systemName: "forward.end.fill",
                    label: "Next chapter",
                    enabled: player.canSkipToNextChapter
                ) {
                    player.nextChapter()
                }
            }

            HStack(spacing: 12) {
                speedMenu
                Spacer()
                sleepMenu
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(Color(uiColor: .secondarySystemBackground))
        .overlay(alignment: .top) { Divider() }
    }

    private var chapterMenu: some View {
        Menu {
            ForEach(player.book.chapters) { chapter in
                Button {
                    player.openChapter(index: chapter.index)
                } label: {
                    if chapter.index == player.currentChapterIndex {
                        Label(chapter.title, systemImage: "checkmark")
                    } else {
                        Text(chapter.title)
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(player.currentChapter?.title ?? "Chapter")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption.weight(.bold))
                Spacer(minLength: 0)
            }
            .frame(minHeight: 36)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("Choose chapter")
    }

    private var speedMenu: some View {
        Menu {
            ForEach(PlaybackController.ratePresets, id: \.self) { value in
                Button {
                    player.setRate(value)
                } label: {
                    if abs(value - player.rate) < 0.01 {
                        Label(formatRate(value), systemImage: "checkmark")
                    } else {
                        Text(formatRate(value))
                    }
                }
            }
        } label: {
            Text(formatRate(player.rate))
                .font(.headline.monospacedDigit())
                .frame(minWidth: 72, minHeight: 48)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Playback speed \(formatRate(player.rate))")
    }

    private var sleepMenu: some View {
        Menu {
            Button("Off") { player.clearSleep() }
            Button("15 minutes") { player.setSleep(minutes: 15) }
            Button("30 minutes") { player.setSleep(minutes: 30) }
            Button("45 minutes") { player.setSleep(minutes: 45) }
            Button("60 minutes") { player.setSleep(minutes: 60) }
            Button("End of chapter") { player.setSleepEndOfChapter() }
        } label: {
            Image(systemName: player.sleepDeadline != nil || player.sleepAtChapterEnd ? "moon.zzz.fill" : "moon.zzz")
                .font(.title3)
                .frame(width: 52, height: 48)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Sleep timer")
    }

    private var sleepText: String? {
        if player.sleepAtChapterEnd { return "End of chapter" }
        guard let deadline = player.sleepDeadline else { return nil }
        return formatClock(max(0, deadline.timeIntervalSinceNow))
    }

    private func transportButton(systemName: String, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.title2)
                .frame(width: 52, height: 56)
                .contentShape(Rectangle())
        }
        .disabled(!enabled)
        .accessibilityLabel(label)
    }
}

private func formatClock(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds > 0 else { return "0:00" }
    let total = Int(seconds.rounded(.down))
    let hours = total / 3600
    let minutes = (total % 3600) / 60
    let secs = total % 60
    if hours > 0 {
        return String(format: "%d:%02d:%02d", hours, minutes, secs)
    }
    return String(format: "%d:%02d", minutes, secs)
}

private func formatRate(_ value: Double) -> String {
    var text = String(format: "%.2f", value)
    while text.contains(".") && (text.hasSuffix("0") || text.hasSuffix(".")) {
        text.removeLast()
    }
    return text + "×"
}
