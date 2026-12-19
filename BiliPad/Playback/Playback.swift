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
    private var library: Library?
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
            load(selected, qn: 80, resume: time)
        } catch {
            if !Task.isCancelled { fail(error) }
        }
    }

    func choose(_ next: Part) {
        guard next != part else { return }
        record()
        load(next, qn: quality ?? 80, resume: 0)
    }

    func changeQuality(_ value: Int) {
        guard let part, value != quality else { return }
        load(part, qn: value, resume: elapsed, autoplay: wantsPlay)
    }

    func retry() {
        guard let part else { return }
        load(part, qn: quality ?? 80, resume: elapsed)
    }

    private func load(_ selected: Part, qn: Int, resume: Double, autoplay: Bool = true) {
        guard let library, let info else { return }
        sourceTask?.cancel()
        generation += 1
        player.pause()
        player.replaceCurrentItem(with: nil)
        source = nil
        isSeeking = false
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
        sourceTask = Task {
            do {
                let stream = try await library.client.stream(info.video.id, cid: selected.id, quality: qn)
                try Task.checkCancellation()
                let audio = AVAudioSession.sharedInstance()
                try audio.setCategory(.playback, mode: .moviePlayback)
                try audio.setActive(true)
                source = stream
                choices = stream.options
                quality = stream.quality
                attach(stream.urls[0])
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
            if wantsPlay { player.playImmediately(atRate: speed) }
        }
        if isSeeking { return }
        let time = player.currentTime().seconds
        guard time.isFinite else { return }
        elapsed = max(0, time)
        playing = player.timeControlStatus == .playing
        waiting = player.timeControlStatus == .waitingToPlayAtSpecifiedRate
        if time > 0 { hasFrame = true }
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
        guard seconds.isFinite, duration > 0 else { return }
        let target = min(max(0, seconds), duration)
        elapsed = target
        ended = false
        generation += 1
        let sequence = generation
        isSeeking = true
        let tolerance = CMTime(seconds: 0.15, preferredTimescale: 600)
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: tolerance, toleranceAfter: tolerance) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.generation == sequence else { return }
                self.isSeeking = false
            }
        }
    }

    func toggle() {
        if playing || waiting {
            pause()
        } else {
            if ended { move(to: 0) }
            wantsPlay = true
            player.playImmediately(atRate: speed)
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
        generation += 1
        pause()
        player.replaceCurrentItem(with: nil)
    }
}
