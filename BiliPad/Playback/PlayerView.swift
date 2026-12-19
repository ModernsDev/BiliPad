import SwiftUI

struct PlayerView: View {
    let playback: Playback
    let poster: URL?
    @Binding var fullscreen: Bool
    let retry: () -> Void
    @AppStorage("showDanmaku") private var showDanmaku = false
    @Environment(Library.self) private var library
    @AppStorage("subtitleLanguage") private var subtitleLanguage = ""
    @State private var tracks: [SubtitleTrack] = []
    @State private var lines: Subtitles?
    @State private var subtitleError: String?
    @State private var subtitleRetry = 0
    @State private var subtitleLoading = false
    @State private var bullets: [Bullet] = []
    @State private var bulletError: String?
    @State private var bulletRetry = 0
    @State private var bulletLoading = false
    @State private var visible = true
    @State private var scrubbing: Double?
    @State private var hideTask: Task<Void, Never>?
    @State private var jumpHint: Int?
    @State private var hintTask: Task<Void, Never>?
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    var body: some View {
        ZStack {
            Color.black
            VideoSurface(player: playback.player)
            if !playback.hasFrame && playback.loading, let poster {
                Artwork(url: poster, pixels: 960) { Color.black }.opacity(0.5)
            }
            if showDanmaku && !bullets.isEmpty && playback.hasFrame {
                Danmaku(playback: playback, bullets: bullets, hasSubtitles: lines != nil)
            }
            GeometryReader { proxy in
                Color.clear.contentShape(Rectangle())
                    .onTapGesture(count: 2) { point in
                        guard !playback.loading else { return }
                        let third = proxy.size.width / 3
                        if point.x < third { jump(-10) }
                        else if point.x > third * 2 { jump(10) }
                        else { playback.toggle() }
                    }
                    .onTapGesture {
                        visible.toggle()
                        if visible { scheduleHide() }
                    }
            }
            if let error = playback.issue {
                VStack(spacing: 10) {
                    Text(error).font(.callout).multilineTextAlignment(.center)
                    Button("重新播放", action: retry).buttonStyle(.bordered)
                }.padding(20)
            } else if playback.loading {
                ProgressView().tint(.white).controlSize(.large)
            } else if visible || playback.ended || voiceOver {
                chrome
            } else if playback.waiting {
                ProgressView().tint(.white)
            }
            if let lines, playback.hasFrame, playback.issue == nil {
                SubtitleOverlay(lines: lines, playback: playback, bottom: subtitleBottom)
            }
            if let jumpHint {
                Text(jumpHint > 0 ? "快进 10 秒" : "后退 10 秒")
                    .font(.subheadline.bold()).padding(10).background(.black.opacity(0.6), in: Capsule())
                    .frame(maxWidth: .infinity, alignment: jumpHint < 0 ? .leading : .trailing)
                    .padding(50).allowsHitTesting(false)
            }
            if let skip = playback.skipNotice, playback.issue == nil {
                skipFeedback(skip)
            }
            if fullscreen && (visible || playback.issue != nil || playback.loading || playback.ended) {
                Button { fullscreen = false } label: { icon("chevron.down") }
                    .accessibilityLabel("收起全屏")
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(18)
            }
        }
        .foregroundStyle(.white)
        .buttonStyle(.plain)
        .clipped()
        .onChange(of: playback.playing) {
            visible = true
            scheduleHide()
        }
        .onChange(of: fullscreen) { visible = true; scheduleHide() }
        .onDisappear { hideTask?.cancel(); hintTask?.cancel() }
        .task(id: subtitleRequest) { await loadTracks() }
        .task(id: currentTrack) { await loadSubtitles() }
        .task(id: bulletRequest) {
            guard let request = bulletRequest else {
                bullets = []
                bulletLoading = false
                bulletError = nil
                return
            }
            bullets = []
            bulletError = nil
            bulletLoading = true
            do {
                let result = try await Bullet.load(cid: request.cid, segment: request.segment)
                try Task.checkCancellation()
                bullets = result
            } catch {
                if Task.isCancelled { return }
                bulletError = error.localizedDescription
                visible = true
                scheduleHide()
            }
            bulletLoading = false
        }
    }

    private struct BulletRequest: Equatable {
        let cid: Int
        let segment: Int
        let retry: Int
    }

    private var bulletRequest: BulletRequest? {
        guard showDanmaku, let cid = playback.part?.id else { return nil }
        let time = min(playback.elapsed, max(0, playback.duration - 0.01))
        return BulletRequest(cid: cid, segment: Int(time / 360) + 1, retry: bulletRetry)
    }

    private var danmakuButton: some View {
        Button {
            showDanmaku.toggle()
            scheduleHide()
        } label: {
            HStack(spacing: 4) {
                Text("弹").font(.system(size: 14, weight: .bold))
                    .frame(width: 25, height: 21)
                    .foregroundStyle(showDanmaku ? .black : .white)
                    .background(showDanmaku ? .white : .clear, in: RoundedRectangle(cornerRadius: 5))
                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(.white, lineWidth: 1.5))
                Text(showDanmaku ? "开" : "关").font(.caption.bold())
            }
            .frame(minWidth: 46, minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(showDanmaku ? "关闭弹幕" : "打开弹幕")
    }

    @ViewBuilder private var bulletStatus: some View {
        if showDanmaku {
            if let bulletError {
                Button {
                    bulletRetry += 1
                    scheduleHide()
                } label: {
                    Label("弹幕加载失败，点此重试", systemImage: "arrow.clockwise")
                        .padding(.horizontal, 12).frame(minHeight: 44)
                        .background(.black.opacity(0.65), in: Capsule())
                }.accessibilityHint(bulletError)
            } else if bulletLoading {
                Text("正在载入弹幕…")
            } else {
                Text(bullets.isEmpty ? "本段暂无弹幕" : "本段 \(bullets.count) 条弹幕")
            }
        }
    }

    private var currentTrack: SubtitleTrack? {
        tracks.first { $0.id == subtitleLanguage }
    }

    private var subtitleBottom: CGFloat {
        let controls = visible || playback.ended || voiceOver
        let bottom: CGFloat = controls ? 76 : 14
        return bottom + (fullscreen ? 22 : 0) + (controls && showDanmaku ? 22 : 0) + (playback.skipNotice != nil ? 48 : 0)
    }

    private var subtitleMenu: some View {
        Menu {
            Button {
                subtitleLanguage = ""
                if !tracks.isEmpty { subtitleError = nil }
                scheduleHide()
            } label: {
                if currentTrack == nil { Label("关闭字幕", systemImage: "checkmark") }
                else { Text("关闭字幕") }
            }
            if let subtitleError {
                Text(subtitleError)
                Button("重新加载字幕", systemImage: "arrow.clockwise") { subtitleRetry += 1; scheduleHide() }
            } else if tracks.isEmpty {
                Text(subtitleLoading ? "正在读取字幕…" : "本集暂无字幕")
            }
            ForEach(tracks) { track in
                Button {
                    subtitleLanguage = track.id
                    scheduleHide()
                } label: {
                    if track == currentTrack { Label(track.title, systemImage: "checkmark") }
                    else { Text(track.title) }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: subtitleError != nil ? "exclamationmark.triangle" : lines != nil ? "captions.bubble.fill" : "captions.bubble")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(subtitleError != nil ? .orange : .white)
                Text("字幕")
            }
            .frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel("字幕")
        .accessibilityValue(subtitleError != nil ? "加载失败" : currentTrack?.title ?? (tracks.isEmpty && !subtitleLoading ? "本集暂无字幕" : "关闭"))
    }

    private struct SubtitleRequest: Equatable {
        let aid: Int
        let cid: Int
        let retry: Int
    }

    private var subtitleRequest: SubtitleRequest? {
        guard let aid = playback.info?.aid, let cid = playback.part?.id else { return nil }
        return SubtitleRequest(aid: aid, cid: cid, retry: subtitleRetry)
    }

    private func loadTracks() async {
        tracks = []
        lines = nil
        subtitleError = nil
        guard let key = subtitleRequest else { subtitleLoading = false; return }
        subtitleLoading = true
        do {
            let values = try await library.client.subtitleTracks(aid: key.aid, cid: key.cid)
            try Task.checkCancellation()
            tracks = values
        } catch {
            if Task.isCancelled { return }
            subtitleError = error.localizedDescription
        }
        subtitleLoading = false
    }

    private func loadSubtitles() async {
        lines = nil
        guard let track = currentTrack else { return }
        subtitleError = nil
        do {
            let result = try await library.client.subtitles(track)
            try Task.checkCancellation()
            lines = result
        } catch {
            if Task.isCancelled { return }
            subtitleError = error.localizedDescription
            visible = true
            scheduleHide()
        }
    }

    private var qualityMenu: some View {
        Menu {
            if playback.supportsAuto {
                Button { playback.changeQuality(nil) } label: {
                    if playback.selectedQuality == nil { Label("自动", systemImage: "checkmark") }
                    else { Text("自动") }
                }
            }
            ForEach(playback.choices, id: \.self) { value in
                Button { playback.changeQuality(value) } label: {
                    if playback.selectedQuality == value { Label(Stream.label(value), systemImage: "checkmark") }
                    else { Text(Stream.label(value)) }
                }
            }
        } label: {
            Text(playback.qualityTitle).frame(minHeight: 44)
        }
        .accessibilityLabel("画质")
        .accessibilityValue(playback.qualityTitle)
    }

    private var sponsorMenu: some View {
        Menu {
            Toggle("自动跳过赞助片段", isOn: Binding(
                get: { playback.sponsorEnabled },
                set: { playback.setSponsorEnabled($0); scheduleHide() }
            ))
            Text(playback.sponsorStatus)
            if playback.sponsorError != nil {
                Button("重新加载", systemImage: "arrow.clockwise") { playback.loadSponsors() }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: playback.sponsorError == nil ? "forward.end.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(playback.sponsorEnabled ? playback.sponsorError == nil ? .mint : .orange : .white)
                Text(playback.sponsorEnabled ? "自动跳过" : "跳过已关")
            }
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 10).frame(height: 28)
            .background(.black.opacity(0.58), in: Capsule())
            .frame(minHeight: 44)
        }
        .accessibilityLabel("SponsorBlock")
        .accessibilityValue(playback.sponsorStatus)
    }

    private func skipFeedback(_ skip: SponsorTimeline.Skip) -> some View {
        let seconds = max(1, Int((skip.to - skip.from).rounded()))
        return Button {
            playback.undoSkip()
            scheduleHide()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "forward.end.fill").foregroundStyle(.mint)
                Text("已跳过赞助 · \(seconds) 秒").monospacedDigit()
                Text("撤销").foregroundStyle(.mint).bold()
            }
            .font(.subheadline)
            .padding(.horizontal, 16).frame(minHeight: 44)
            .background(.black.opacity(0.78), in: Capsule())
        }
        .accessibilityLabel("已跳过 \(seconds) 秒赞助，撤销")
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .padding(.leading, fullscreen ? 28 : 14)
        .padding(.bottom, (visible || playback.ended || voiceOver ? 72 : 14) + (fullscreen ? 22 : 0))
        .task(id: skip) {
            do { try await Task.sleep(for: .seconds(voiceOver ? 10 : 5)) } catch { return }
            if playback.skipNotice == skip { playback.dismissSkip() }
        }
    }

    private var chrome: some View {
        GeometryReader { proxy in
            let compact = proxy.size.width < 590
            ZStack {
                LinearGradient(colors: [.black.opacity(0.25), .clear, .black.opacity(0.72)],
                               startPoint: .top, endPoint: .bottom)
                    .allowsHitTesting(false)
                HStack(spacing: compact ? 24 : 42) {
                    Button { jump(-10) } label: { icon("gobackward.10", 26) }.accessibilityLabel("后退 10 秒")
                    if playback.waiting {
                        ProgressView().tint(.white).frame(width: 58, height: 58)
                    } else {
                        Button {
                            playback.toggle()
                            scheduleHide()
                        } label: {
                            icon(playback.ended ? "arrow.counterclockwise" : playback.playing ? "pause.fill" : "play.fill", 30)
                                .frame(width: 60, height: 60).background(.black.opacity(0.48), in: Circle())
                        }
                        .accessibilityLabel(playback.ended ? "重播" : playback.playing ? "暂停" : "播放")
                        .keyboardShortcut(.space, modifiers: [])
                    }
                    Button { jump(10) } label: { icon("goforward.10", 26) }.accessibilityLabel("快进 10 秒")
                }
                VStack(spacing: 0) {
                    HStack(spacing: 10) {
                        Spacer()
                        sponsorMenu
                    }
                    Spacer()
                    if !compact || bulletError != nil {
                        bulletStatus.font(.caption.weight(.medium))
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    scrubber
                    HStack(spacing: compact ? 9 : 16) {
                        Text("\(Int(scrubbing ?? playback.elapsed).clock) / \(Int(playback.duration).clock)")
                            .monospacedDigit().font(.system(size: 13, weight: .medium)).minimumScaleFactor(0.75)
                        Spacer(minLength: 0)
                        danmakuButton
                        subtitleMenu
                        qualityMenu
                        Menu {
                            ForEach([Float(0.5), 0.75, 1, 1.25, 1.5, 1.75, 2], id: \.self) { rate in
                                Button {
                                    playback.setRate(rate)
                                    scheduleHide()
                                } label: {
                                    if rate == playback.speed { Label("\(rate.formatted())×", systemImage: "checkmark") }
                                    else { Text("\(rate.formatted())×") }
                                }
                            }
                        } label: {
                            Text("\(playback.speed.formatted())×").frame(minWidth: 34, minHeight: 40)
                        }.accessibilityLabel("倍速")
                        Button { fullscreen.toggle() } label: {
                            icon(fullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right", 18)
                        }.accessibilityLabel(fullscreen ? "退出全屏" : "全屏")
                    }
                    .font(.system(size: 14, weight: .semibold)).lineLimit(1)
                }
                .padding(.horizontal, fullscreen ? 28 : 14)
                .padding(.top, fullscreen ? 16 : 4)
                .padding(.bottom, fullscreen ? 22 : 2)
            }
            .shadow(color: .black.opacity(0.4), radius: 1)
        }
    }

    private var scrubber: some View {
        GeometryReader { geometry in
            let width = max(1, geometry.size.width)
            let progress = min(1, (scrubbing ?? playback.elapsed) / max(1, playback.duration))
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.48)).frame(height: 4)
                Capsule().fill(Color.biliPink).frame(width: progress * width, height: 4)
                if playback.duration > 0 {
                    ForEach(playback.sponsors.ranges, id: \.self) { range in
                        let start = range.lowerBound / playback.duration
                        let end = min(1, range.upperBound / playback.duration)
                        Capsule().fill(.mint)
                            .frame(width: max(2, (end - start) * width), height: 5)
                            .offset(x: start * width)
                    }
                }
                Circle().fill(Color.biliPink).frame(width: 13, height: 13).offset(x: progress * width - 6.5)
            }
            .frame(height: 24)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { value in
                    hideTask?.cancel()
                    scrubbing = min(max(0, value.location.x / width), 1) * playback.duration
                }
                .onEnded { _ in
                    if let scrubbing { playback.move(to: scrubbing) }
                    scrubbing = nil
                    scheduleHide()
                })
        }
        .frame(height: 24)
        .accessibilityRepresentation {
            Slider(value: Binding(get: { playback.elapsed }, set: { playback.move(to: $0) }),
                   in: 0...max(1, playback.duration), step: 10)
                .accessibilityLabel("播放进度")
                .accessibilityValue(Int(playback.elapsed).clock)
        }
    }

    private func icon(_ name: String, _ size: CGFloat = 20) -> some View {
        Image(systemName: name).font(.system(size: size, weight: .semibold))
            .frame(width: 44, height: 44).contentShape(Rectangle())
    }

    private func jump(_ seconds: Int) {
        playback.move(to: playback.elapsed + Double(seconds))
        hintTask?.cancel()
        jumpHint = seconds
        hintTask = Task {
            do { try await Task.sleep(for: .milliseconds(650)) } catch { return }
            jumpHint = nil
        }
        scheduleHide()
    }

    private func scheduleHide() {
        hideTask?.cancel()
        guard playback.playing else { return }
        hideTask = Task {
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            if scrubbing == nil && playback.playing { visible = false }
        }
    }
}
