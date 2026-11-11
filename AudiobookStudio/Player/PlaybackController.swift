import AudiobookStudioCore
import AVFoundation
import Combine
import MediaPlayer
import UIKit

/// Lock screen, Control Center, and CarPlay Now Playing share one command center.
/// The visible reader claims it; leaving the book resigns without tearing down a newer claim.
final class RemoteCommandRouter {
    static let shared = RemoteCommandRouter()

    private weak var player: PlaybackController?
    private var installed = false

    func claim(_ player: PlaybackController) {
        self.player = player
        installIfNeeded()
        UIApplication.shared.beginReceivingRemoteControlEvents()
    }

    /// Returns true when `player` was the active one.
    @discardableResult
    func resign(_ player: PlaybackController) -> Bool {
        guard self.player === player else { return false }
        self.player = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        return true
    }

    private func installIfNeeded() {
        guard !installed else { return }
        installed = true
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.isEnabled = true
        center.pauseCommand.isEnabled = true
        center.togglePlayPauseCommand.isEnabled = true
        center.nextTrackCommand.isEnabled = true
        center.previousTrackCommand.isEnabled = true
        center.changePlaybackPositionCommand.isEnabled = true
        center.changePlaybackRateCommand.isEnabled = true
        center.skipBackwardCommand.isEnabled = true
        center.skipForwardCommand.isEnabled = true
        center.skipBackwardCommand.preferredIntervals = [NSNumber(value: 15)]
        center.skipForwardCommand.preferredIntervals = [NSNumber(value: 30)]
        center.changePlaybackRateCommand.supportedPlaybackRates = PlaybackController.ratePresets.map { NSNumber(value: $0) }

        center.playCommand.addTarget { _ in
            RemoteCommandRouter.shared.perform { $0.play() }
        }
        center.pauseCommand.addTarget { _ in
            RemoteCommandRouter.shared.perform { $0.pause() }
        }
        center.togglePlayPauseCommand.addTarget { _ in
            RemoteCommandRouter.shared.perform { $0.togglePlay() }
        }
        center.nextTrackCommand.addTarget { _ in
            RemoteCommandRouter.shared.perform { $0.nextChapter() }
        }
        center.previousTrackCommand.addTarget { _ in
            RemoteCommandRouter.shared.perform { $0.previousChapter() }
        }
        center.skipForwardCommand.addTarget { event in
            let interval = (event as? MPSkipIntervalCommandEvent)?.interval ?? 30
            return RemoteCommandRouter.shared.perform { $0.skip(by: interval) }
        }
        center.skipBackwardCommand.addTarget { event in
            let interval = (event as? MPSkipIntervalCommandEvent)?.interval ?? 15
            return RemoteCommandRouter.shared.perform { $0.skip(by: -interval) }
        }
        center.changePlaybackPositionCommand.addTarget { event in
            guard let position = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime else {
                return .commandFailed
            }
            return RemoteCommandRouter.shared.perform { $0.seek(to: position) }
        }
        center.changePlaybackRateCommand.addTarget { event in
            guard let rate = (event as? MPChangePlaybackRateCommandEvent)?.playbackRate else {
                return .commandFailed
            }
            return RemoteCommandRouter.shared.perform { $0.setRate(Double(rate)) }
        }
    }

    private func perform(_ body: @escaping (PlaybackController) -> Void) -> MPRemoteCommandHandlerStatus {
        let run = { () -> Bool in
            guard let player = self.player else { return false }
            body(player)
            return true
        }
        let ok: Bool
        if Thread.isMainThread {
            ok = run()
        } else {
            ok = DispatchQueue.main.sync(execute: run)
        }
        return ok ? .success : .commandFailed
    }
}

final class PlaybackController: ObservableObject {
    static let ratePresets: [Double] = [0.75, 1, 1.25, 1.5, 1.75, 2, 2.25, 2.5]

    let book: LoadedBook
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var isPlaying = false
    @Published private(set) var rate: Double = 1
    @Published private(set) var currentChapterIndex: Int = 0
    @Published var playbackError: String?
    @Published private(set) var sleepDeadline: Date?
    @Published private(set) var sleepAtChapterEnd = false

    private let resumeStore: ResumeStore
    private let player = AVPlayer()
    private var timeObserver: Any?
    private var statusObservation: NSKeyValueObservation?
    private var itemObservers: [NSObjectProtocol] = []
    private var sessionObservers: [NSObjectProtocol] = []
    private var sleepTimer: Timer?
    private var didStartSession = false
    private var resumeAfterInterruption = false
    private var tick = 0
    private var nowPlayingTick = 0

    init(book: LoadedBook, resume: ResumeStore) {
        self.book = book
        self.resumeStore = resume
        player.automaticallyWaitsToMinimizeStalling = false
        let saved = resume.load(bookID: book.id)
        rate = Self.clampRate(saved?.rate ?? 1)
        player.defaultRate = Float(rate)
        if let chapter = book.chapters.first(where: { $0.index == saved?.chapterIndex }) ?? book.chapters.first {
            open(chapter, at: saved?.timeSeconds ?? 0, autoplay: false)
        }
        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            self?.handleTick(time)
        }
    }

    deinit {
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
        }
        sleepTimer?.invalidate()
        sessionObservers.forEach { NotificationCenter.default.removeObserver($0) }
        itemObservers.forEach { NotificationCenter.default.removeObserver($0) }
        if RemoteCommandRouter.shared.resign(self) {
            try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        }
    }

    var currentChapter: LoadedChapter? {
        book.chapters.first { $0.index == currentChapterIndex }
    }

    var canSkipToPreviousChapter: Bool {
        guard let current = currentChapter else { return false }
        return book.chapters.contains { $0.index < current.index }
    }

    var canSkipToNextChapter: Bool {
        guard let current = currentChapter else { return false }
        return book.chapters.contains { $0.index > current.index }
    }

    var canUsePreviousButton: Bool {
        currentTime > 3 || canSkipToPreviousChapter
    }

    func startSession() {
        RemoteCommandRouter.shared.claim(self)
        guard !didStartSession else {
            updateNowPlaying(force: true)
            return
        }
        didStartSession = true
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .spokenAudio, options: [])
            try session.setActive(true)
        } catch {
            playbackError = "Audio couldn't start. \(error.localizedDescription)"
        }
        installSessionObservers()
        updateNowPlaying(force: true)
    }

    func togglePlay() {
        if isPlaying {
            pause()
        } else {
            play()
        }
    }

    func play() {
        startSession()
        if duration > 0, currentTime >= duration - 0.35 {
            if let chapter = adjacentChapter(forward: true) ?? currentChapter {
                open(chapter, at: 0, autoplay: true)
                return
            }
        }
        player.playImmediately(atRate: Float(rate))
        isPlaying = true
        updateNowPlaying(force: true)
    }

    func pause() {
        player.pause()
        isPlaying = false
        persistNow()
        updateNowPlaying(force: true)
    }

    func skip(by delta: Double) {
        let target = min(max(0, currentTime + delta), max(duration, 0))
        seek(to: target)
    }

    func seek(to time: TimeInterval) {
        let upper = max(duration, 0)
        let clamped = min(max(0, time), upper)
        currentTime = clamped
        let tolerance = CMTime(seconds: 0.08, preferredTimescale: 600)
        player.seek(
            to: CMTime(seconds: clamped, preferredTimescale: 600),
            toleranceBefore: tolerance,
            toleranceAfter: tolerance
        ) { [weak self] _ in
            DispatchQueue.main.async {
                self?.currentTime = clamped
                self?.persistNow()
                self?.updateNowPlaying(force: true)
            }
        }
        persistNow()
        updateNowPlaying(force: true)
    }

    func seek(toSegmentID id: String) {
        guard let segment = currentChapter?.segments.first(where: { $0.id == id }) else { return }
        seek(to: segment.start)
    }

    func nextChapter() {
        guard let chapter = adjacentChapter(forward: true) else { return }
        open(chapter, at: 0, autoplay: isPlaying)
    }

    func previousChapter() {
        let keepPlaying = isPlaying
        if currentTime > 3 {
            seek(to: 0)
            return
        }
        guard let chapter = adjacentChapter(forward: false) else {
            seek(to: 0)
            return
        }
        open(chapter, at: 0, autoplay: keepPlaying)
    }

    func openChapter(index: Int) {
        guard let chapter = book.chapters.first(where: { $0.index == index }) else { return }
        let shouldPlay = isPlaying
        open(chapter, at: 0, autoplay: shouldPlay)
    }

    func setRate(_ newRate: Double) {
        rate = Self.clampRate(newRate)
        player.defaultRate = Float(rate)
        if isPlaying {
            player.rate = Float(rate)
        }
        persistNow()
        updateNowPlaying(force: true)
    }

    func setSleep(minutes: Int) {
        sleepAtChapterEnd = false
        sleepDeadline = Date().addingTimeInterval(TimeInterval(minutes * 60))
        scheduleSleepTimer()
    }

    func setSleepEndOfChapter() {
        sleepTimer?.invalidate()
        sleepTimer = nil
        sleepDeadline = nil
        sleepAtChapterEnd = true
    }

    func clearSleep() {
        sleepTimer?.invalidate()
        sleepTimer = nil
        sleepDeadline = nil
        sleepAtChapterEnd = false
    }

    func persistNow() {
        guard let chapter = currentChapter else { return }
        let position = PlaybackPosition(
            bookID: book.id,
            chapterIndex: chapter.index,
            timeSeconds: max(0, currentTime.isFinite ? currentTime : 0),
            rate: rate,
            updatedAt: Date()
        )
        try? resumeStore.save(position)
    }

    static func clampRate(_ value: Double) -> Double {
        guard value.isFinite else { return 1 }
        return min(2.5, max(0.75, value))
    }

    private func open(_ chapter: LoadedChapter, at time: TimeInterval, autoplay: Bool) {
        itemObservers.forEach { NotificationCenter.default.removeObserver($0) }
        itemObservers.removeAll()
        currentChapterIndex = chapter.index
        duration = max(0, chapter.duration)
        let item = AVPlayerItem(url: chapter.audioURL)
        item.audioTimePitchAlgorithm = .timeDomain
        statusObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            guard item.status == .failed else { return }
            let message = item.error?.localizedDescription ?? "The audio file could not be played."
            DispatchQueue.main.async {
                self?.playbackError = message
                self?.isPlaying = false
            }
        }
        let endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            self?.handleEnded()
        }
        let failObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] note in
            let underlying = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            self?.playbackError = underlying?.localizedDescription ?? "Playback stopped before the end of the chapter."
            self?.isPlaying = false
            self?.persistNow()
        }
        itemObservers = [endObserver, failObserver]
        player.replaceCurrentItem(with: item)
        let start = min(max(0, time), duration)
        currentTime = start
        if start > 0.05 {
            let tolerance = CMTime(seconds: 0.12, preferredTimescale: 600)
            player.seek(
                to: CMTime(seconds: start, preferredTimescale: 600),
                toleranceBefore: tolerance,
                toleranceAfter: tolerance
            )
        }
        if autoplay {
            player.playImmediately(atRate: Float(rate))
            isPlaying = true
        } else {
            player.pause()
            isPlaying = false
        }
        persistNow()
        updateNowPlaying(force: true)
    }

    private func handleEnded() {
        if sleepAtChapterEnd {
            sleepAtChapterEnd = false
            pause()
            return
        }
        if let chapter = adjacentChapter(forward: true) {
            open(chapter, at: 0, autoplay: true)
        } else {
            isPlaying = false
            currentTime = duration
            player.pause()
            persistNow()
            updateNowPlaying(force: true)
        }
    }

    private func adjacentChapter(forward: Bool) -> LoadedChapter? {
        let ordered = book.chapters.sorted { $0.index < $1.index }
        guard let position = ordered.firstIndex(where: { $0.index == currentChapterIndex }) else {
            return nil
        }
        let next = forward ? position + 1 : position - 1
        guard ordered.indices.contains(next) else { return nil }
        return ordered[next]
    }

    private func handleTick(_ time: CMTime) {
        let seconds = time.seconds
        if seconds.isFinite, !seconds.isNaN {
            currentTime = max(0, seconds)
        }
        tick += 1
        if tick % 20 == 0 {
            persistNow()
        }
        if let deadline = sleepDeadline, Date() >= deadline {
            clearSleep()
            pause()
            return
        }
        updateNowPlaying(force: false)
    }

    private func scheduleSleepTimer() {
        sleepTimer?.invalidate()
        guard let deadline = sleepDeadline else { return }
        let timer = Timer(fire: deadline, interval: 0, repeats: false) { [weak self] _ in
            self?.clearSleep()
            self?.pause()
        }
        RunLoop.main.add(timer, forMode: .common)
        sleepTimer = timer
    }

    private func installSessionObservers() {
        let center = NotificationCenter.default
        let interruption = center.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] note in
            self?.handleInterruption(note)
        }
        let route = center.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] note in
            self?.handleRouteChange(note)
        }
        let reset = center.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: [])
            try? AVAudioSession.sharedInstance().setActive(true)
            self.pause()
        }
        let terminate = center.addObserver(
            forName: UIApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.persistNow()
        }
        sessionObservers = [interruption, route, reset, terminate]
    }

    private func handleInterruption(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        switch type {
        case .began:
            resumeAfterInterruption = isPlaying
            pause()
        case .ended:
            let optionsRaw = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let options = AVAudioSession.InterruptionOptions(rawValue: optionsRaw)
            if options.contains(.shouldResume), resumeAfterInterruption {
                try? AVAudioSession.sharedInstance().setActive(true)
                play()
            }
            resumeAfterInterruption = false
        default:
            break
        }
    }

    private func handleRouteChange(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
              let reason = AVAudioSession.RouteChangeReason(rawValue: raw) else { return }
        // Headphones unplugged or the car/Bluetooth route went away.
        if reason == .oldDeviceUnavailable {
            pause()
        }
    }

    private func updateNowPlaying(force: Bool) {
        guard didStartSession else { return }
        if !force {
            nowPlayingTick += 1
            if nowPlayingTick % 4 != 0 { return }
        }
        let ordered = book.chapters.sorted { $0.index < $1.index }
        let position = ordered.firstIndex { $0.index == currentChapterIndex } ?? 0
        let chapterTitle = currentChapter?.title ?? book.title
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: chapterTitle,
            MPMediaItemPropertyArtist: book.author,
            MPMediaItemPropertyAlbumTitle: book.title,
            MPMediaItemPropertyMediaType: NSNumber(value: MPMediaType.audioBook.rawValue),
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? rate : 0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: rate,
            MPNowPlayingInfoPropertyChapterNumber: position + 1,
            MPNowPlayingInfoPropertyChapterCount: book.chapters.count,
        ]
        if !isPlaying {
            info[MPNowPlayingInfoPropertyPlaybackRate] = 0
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}
