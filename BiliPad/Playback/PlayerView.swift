import SwiftUI

struct PlayerView: View {
    let playback: Playback
    let poster: URL?
    @Binding var fullscreen: Bool
    let retry: () -> Void
    @AppStorage("showDanmaku") private var showDanmaku = false
    @State private var bullets: [Bullet] = []
    @State private var bulletError: String?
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
                Danmaku(playback: playback, bullets: bullets)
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
        .task(id: showDanmaku ? playback.part?.id : nil) {
            bullets = []
            bulletError = nil
            guard showDanmaku, let cid = playback.part?.id else { return }
            do {
                let result = try await Bullet.load(cid: cid)
                try Task.checkCancellation()
                bullets = result
                if result.isEmpty { bulletError = "当前分 P 暂无弹幕" }
            } catch {
                if !Task.isCancelled { bulletError = "弹幕加载失败" }
            }
        }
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
                        if let bulletError { Text(bulletError).font(.caption) }
                        sponsorMenu
                        Button {
                            showDanmaku.toggle()
                            scheduleHide()
                        } label: {
                            Text("弹").font(.system(size: 15, weight: .bold))
                                .frame(width: 27, height: 23)
                                .foregroundStyle(showDanmaku ? .black : .white)
                                .background(showDanmaku ? .white : .clear, in: RoundedRectangle(cornerRadius: 6))
                                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.white, lineWidth: 1.5))
                                .frame(width: 44, height: 44)
                        }
                        .accessibilityLabel(showDanmaku ? "关闭弹幕" : "打开弹幕")
                    }
                    Spacer()
                    scrubber
                    HStack(spacing: compact ? 9 : 16) {
                        Text("\(Int(scrubbing ?? playback.elapsed).clock) / \(Int(playback.duration).clock)")
                            .monospacedDigit().font(.system(size: 13, weight: .medium)).minimumScaleFactor(0.75)
                        Spacer(minLength: 0)
                        Menu {
                            ForEach(playback.choices, id: \.self) { value in
                                Button {
                                    playback.changeQuality(value)
                                } label: {
                                    if playback.quality == value { Label(Stream.label(value), systemImage: "checkmark") }
                                    else { Text(Stream.label(value)) }
                                }
                            }
                        } label: {
                            Text(Stream.label(playback.quality ?? 0)).frame(minHeight: 40)
                        }.accessibilityLabel("画质")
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
