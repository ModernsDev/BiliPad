import CoreImage.CIFilterBuiltins
import SwiftUI

struct AccountView: View {
    var renewing = false
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var qr: UIImage?
    @State private var status = "正在获取二维码…"
    @State private var issue: String?
    @State private var refresh = 0
    @State private var confirm = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    if let account = library.account, !renewing {
                        Avatar(url: account.avatar, name: account.name, size: 90)
                        Text(account.name).font(.title2.bold())
                        Text("退出后将清除这台 iPad 上的登录信息。本机收藏和历史记录会保留。")
                            .multilineTextAlignment(.center).foregroundStyle(.secondary)
                        Button("退出登录", role: .destructive) { confirm = true }
                            .buttonStyle(.bordered)
                            .confirmationDialog("退出 B 站账号？", isPresented: $confirm) {
                                Button("退出登录", role: .destructive) {
                                    Task {
                                        do {
                                            try await library.client.signOut()
                                            library.showingAccount = false
                                            library.account = nil
                                            dismiss()
                                        } catch { issue = error.localizedDescription }
                                    }
                                }
                            }
                        if let issue { Text(issue).foregroundStyle(.secondary) }
                    } else {
                        VStack(spacing: 10) {
                            Image("BiliTV").resizable().scaledToFit().frame(width: 42, height: 42).foregroundStyle(Color.biliPink)
                            Text(renewing ? "扫码开启互动" : "登录 BiliPad").font(.title.bold())
                            Text(renewing ? "请重新扫码一次，开启点赞、投币和收藏。扫码后不会自动提交，请再点一次想做的操作。" : "登录哔哩哔哩后，查看个性化推荐和会员画质")
                                .foregroundStyle(.secondary).multilineTextAlignment(.center)
                        }
                        if let issue {
                            ProblemView(message: issue) { refresh += 1 }
                        } else {
                            Group {
                                if let qr {
                                    Image(uiImage: qr).interpolation(.none).resizable().scaledToFit()
                                        .padding(16).background(.white).clipShape(RoundedRectangle(cornerRadius: 14))
                                        .accessibilityLabel("哔哩哔哩登录二维码")
                                } else { ProgressView() }
                            }.frame(width: 240, height: 240)
                            Text(status).font(.headline)
                        }
                        Text("无需输入密码。登录信息仅保存在这台 iPad 的钥匙串中。")
                            .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                }
                .padding(28).frame(maxWidth: 465)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .defaultScrollAnchor(.center)
            .toolbar {
                if library.account != nil {
                    ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                }
            }
        }
        .presentationDetents([.height(560), .large])
        .task(id: refresh) {
            guard renewing || library.account == nil else { return }
            await scan()
        }
    }

    private func scan() async {
        issue = nil
        qr = nil
        status = "正在获取二维码…"
        do {
            let code = try await library.client.newCode()
            let filter = CIFilter.qrCodeGenerator()
            filter.message = Data(code.url.absoluteString.utf8)
            guard let image = filter.outputImage,
                  let cg = CIContext().createCGImage(image, from: image.extent) else { throw BiliError.malformed }
            qr = UIImage(cgImage: cg)
            status = "请使用哔哩哔哩 App 扫码"
            for _ in 0..<90 {
                try await Task.sleep(for: .seconds(2))
                switch try await library.client.poll(code) {
                case .waiting: break
                case .scanned: status = "已扫码，请在手机上确认"
                case .authenticated(let account):
                    library.account = account
                    if renewing { dismiss() }
                    return
                }
            }
            throw BiliError.expiredQR
        } catch {
            if !Task.isCancelled { issue = error.localizedDescription }
        }
    }
}
