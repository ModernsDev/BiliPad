import AVFoundation
import Observation

@MainActor @Observable
final class Playback {
    let player = AVPlayer()
    private(set) var info: VideoInfo?
    private(set) var part: Part?
    private(set) var elapsed: Double = 0
    private(set) var duration: Double = 0
    private(set) var quality: Int?
    private(set) var choices: [Int] = []
    private(set) var speed: Float = 1
    private(set) var playing = false
    private(set) var waiting = false
    private(set) var ended = false
    private(set) var issue: String?
    private(set) var loading = true
    private(set) var hasFrame = false
    private(set) var sponsorEnabled = UserDefaults.standard.object(forKey: "skipSponsors") as? Bool ?? true
    private(set) var sponsors = SponsorTimeline()
    private(set) var sponsorError: String?
    private(set) var skipNotice: SponsorTimeline.Skip?
    private var sponsorData: SponsorBlock?
    private var sponsorTask: Task<Void, Never>?
    private var library: Library?
    private(set) var selectedQuality: Int?
    private var adaptive: DASH?
    private var mediaServer: MediaServer?
    private var estimate = BandwidthEstimate()
    private var loadingID = UUID()
    private var source: Stream?
    private var backupIndex = 0
    private var wantsPlay = true
    private var pendingSeek: Double?
    private var lastRecordTime: Double = 0
    private var generation = 0
    private var sourceTask: Task<Void, Never>?

    func start(_ destination: Destination, library: Library) async {
        self.library = library
        loading = true
        issue = nil
        do {
            let details = try await library.client.detail(destination.id)
            try Task.checkCancellation()
            info = details
            let previous = library.history.first { $0.id == destination.id }
            let selected = details.parts.first { part in
                if let page = destination.part { return page == part.index }
                return previous?.cid == part.id
            } ?? details.parts[0]
            let time = previous?.cid == selected.id ? (previous?.resumeAt ?? 0) : 0
            load(selected, qn: nil, resume: time)
            loadSponsors()
        } catch {
            if !Task.isCancelled { fail(error) }
        }
    }

    var sponsorStatus: String {
        if !sponsorEnabled { return "已关闭" }
        if let sponsorError { return sponsorError }
        if sponsorData == nil { return "正在查询赞助片段" }
        return sponsors.ranges.isEmpty ? "本集暂无赞助标记" : "本集标记了 \(sponsors.ranges.count) 段赞助"
    }

    func setSponsorEnabled(_ enabled: Bool) {
        sponsorEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: "skipSponsors")
        loadSponsors()
    }

    func loadSponsors() {
        sponsorTask?.cancel()
        sponsorData = nil
        sponsorError = nil
        sponsors = SponsorTimeline()
        skipNotice = nil
        guard sponsorEnabled, let bvid = info?.video.id else { return }
        sponsorTask = Task {
            do {
                let data = try await SponsorBlock.load(bvid)
                try Task.checkCancellation()
                sponsorData = data
                if let part { sponsors = SponsorTimeline(data.ranges(for: part)) }
            } catch {
                if !Task.isCancelled { sponsorError = "赞助标记加载失败 · \(error.localizedDescription)" }
            }
        }
    }

    func undoSkip() {
        guard let skipNotice else { return }
        let resume = ended
        sponsors.allow(skipNotice)
        move(to: skipNotice.from)
        if resume { toggle() }
    }

    func dismissSkip() {
        skipNotice = nil
    }

    func choose(_ next: Part) {
        guard next != part else { return }
        record()
        load(next, qn: nil, resume: 0)
    }

    var supportsAuto: Bool { mediaServer != nil }

    var qualityTitle: String {
        let label = quality.map(Stream.label) ?? ""
        guard selectedQuality == nil else { return label }
        return label.isEmpty ? "自动" : "自动 · " + label
    }

    func changeQuality(_ value: Int?) {
        guard let part, value != selectedQuality else { return }
        load(part, qn: value, resume: elapsed, autoplay: wantsPlay)
    }

    func retry() {
        guard let part else { return }
        load(part, qn: selectedQuality, resume: elapsed)
    }

    private func load(_ selected: Part, qn: Int?, resume: Double, autoplay: Bool = true) {
        guard let library, let info else { return }
        sourceTask?.cancel()
        generation += 1
        player.pause()
        player.replaceCurrentItem(with: nil)
        source = nil
        mediaServer = nil
        selectedQuality = qn
        loadingID = UUID()
        let requestID = loadingID
        isSeeking = false
        if part != selected {
            sponsors = SponsorTimeline(sponsorData?.ranges(for: selected) ?? [])
        }
        skipNotice = nil
        part = selected
        elapsed = resume
        duration = Double(selected.duration)
        lastRecordTime = 0
        ended = false
        playing = false
        hasFrame = false
        loading = true
        waiting = false
        issue = nil
        wantsPlay = autoplay
        pendingSeek = resume
        backupIndex = 0
        let measure: @Sendable (Double) -> Void = { [weak self] sample in
            Task { @MainActor in
                guard let self, self.loadingID == requestID, self.selectedQuality == nil else { return }
                self.estimate.measure(sample)
                self.player.currentItem?.preferredPeakBitRate = self.estimate.ceiling(rate: self.speed)
            }
        }
        sourceTask = Task {
            do {
                let dash = try await library.client.dash(info.video.id, cid: selected.id)
                try Task.checkCancellation()
                adaptive = dash
                let audio = AVAudioSession.sharedInstance()
                try audio.setCategory(.playback, mode: .moviePlayback)
                try audio.setActive(true)
                if let dash {
                    choices = dash.videos.map(\.id)
                    if let qn, !choices.contains(qn) {
                        selectedQuality = nil
                        throw BiliError.response("所选画质已不可用，请重试自动画质。")
                    }
                    let server = try MediaServer(dash, quality: qn, speed: measure)
                    let url = try await server.start()
                    try Task.checkCancellation()
                    mediaServer = server
                    quality = qn
                    let item = AVPlayerItem(url: url)
                    item.preferredForwardBufferDuration = 18
                    if qn == nil { item.preferredPeakBitRate = estimate.ceiling(rate: speed) }
                    player.replaceCurrentItem(with: item)
                } else {
                    let stream = try await library.client.stream(info.video.id, cid: selected.id, quality: qn ?? 80)
                    try Task.checkCancellation()
                    source = stream
                    quality = stream.quality
                    selectedQuality = stream.quality
                    choices = stream.options
                    attach(stream.urls[0])
                }
            } catch {
                if !Task.isCancelled { fail(error) }
            }
        }
    }

    private func attach(_ url: URL) {
        let asset = AVURLAsset(url: url, options: [AVURLAssetHTTPUserAgentKey: ClientHeaders.agent])
        let item = AVPlayerItem(asset: asset)
        player.replaceCurrentItem(with: item)
    }

    func observe() async {
        while !Task.isCancelled {
            update()
            do { try await Task.sleep(for: .milliseconds(200)) } catch { break }
        }
    }

    private func update() {
        guard issue == nil, let item = player.currentItem else { return }
        if item.status == .failed || player.status == .failed {
            if let source, source.urls.indices.contains(backupIndex + 1) {
                backupIndex += 1
                generation += 1
                isSeeking = false
                pendingSeek = elapsed
                loading = true
                attach(source.urls[backupIndex])
            } else {
                fail(item.error ?? player.error ?? BiliError.restricted)
            }
            return
        }
        guard item.status == .readyToPlay else { return }
        if item.duration.seconds.isFinite { duration = max(0, item.duration.seconds) }
        if let target = pendingSeek {
            pendingSeek = nil
            loading = false
            if target > 0 { move(to: target) }
            if wantsPlay { player.play() }
        }
        if isSeeking { return }
        let time = player.currentTime().seconds
        guard time.isFinite else { return }
        elapsed = max(0, time)
        playing = player.timeControlStatus == .playing
        waiting = player.timeControlStatus == .waitingToPlayAtSpecifiedRate
        if mediaServer != nil, selectedQuality == nil, let tracks = adaptive?.videos {
            let size = item.presentationSize
            if let match = tracks.last(where: { abs(CGFloat($0.height) - size.height) < 3 && abs(CGFloat($0.width) - size.width) < 5 }) {
                quality = match.id
            }
        }
        if time > 0 { hasFrame = true }
        if playing && !sponsors.ranges.isEmpty, let skip = sponsors.skip(at: time, duration: duration) {
            seek(to: skip.to, skip: skip)
            return
        }
        if wantsPlay && !playing && !waiting && time > 0 && duration > 0 && time >= duration - 0.25 {
            ended = true
            wantsPlay = false
            record()
        } else if playing && (lastRecordTime == 0 || abs(time - lastRecordTime) >= 5) {
            record()
        }
    }

    private var isSeeking = false

    func move(to seconds: Double) {
        seek(to: seconds, skip: nil)
    }

    private func seek(to seconds: Double, skip: SponsorTimeline.Skip?) {
        guard seconds.isFinite, duration > 0 else { return }
        skipNotice = nil
        let target = min(max(0, seconds), duration)
        elapsed = target
        ended = false
        generation += 1
        let sequence = generation
        isSeeking = true
        let tolerance = skip == nil ? CMTime(seconds: 0.15, preferredTimescale: 600) : CMTime.zero
        let destination = CMTime(seconds: target, preferredTimescale: 60_000)
        player.seek(to: destination, toleranceBefore: tolerance, toleranceAfter: tolerance) { [weak self] finished in
            Task { @MainActor in
                guard let self, self.generation == sequence else { return }
                self.isSeeking = false
                if finished, self.sponsorEnabled, let skip { self.skipNotice = skip }
            }
        }
    }

    func toggle() {
        if playing || waiting {
            pause()
        } else {
            if ended { move(to: 0) }
            wantsPlay = true
            player.play()
        }
    }

    func pause() {
        wantsPlay = false
        player.pause()
        playing = false
        waiting = false
        record()
    }

    func setRate(_ value: Float) {
        speed = value
        player.defaultRate = value
        if selectedQuality == nil && mediaServer != nil {
            player.currentItem?.preferredPeakBitRate = estimate.ceiling(rate: value)
        }
        if playing { player.rate = value }
    }

    private func fail(_ error: Error) {
        issue = error.localizedDescription
        loading = false
        playing = false
        waiting = false
        player.pause()
    }

    private func record() {
        guard let info, let part, hasFrame, elapsed > 0 else { return }
        lastRecordTime = elapsed
        library?.record(WatchRecord(video: info.video, cid: part.id, seconds: elapsed, duration: duration))
    }

    func stop() {
        sourceTask?.cancel()
        sourceTask = nil
        mediaServer = nil
        loadingID = UUID()
        sponsorTask?.cancel()
        sponsorTask = nil
        generation += 1
        pause()
        player.replaceCurrentItem(with: nil)
    }
}
