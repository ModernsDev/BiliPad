# BiliPad

面向 iPad mini 6 的非官方哔哩哔哩播放器，使用 SwiftUI 和 AVPlayer，支持 iPadOS 17 及以上版本。

横屏首页采用侧栏和三列视频卡片，播放时左侧看视频和评论，右侧切换推荐和选集。竖屏首页为双列，导航移到底部，播放时在视频下方切换推荐、选集和评论。

## 使用

- 可以浏览推荐、热门和主题，搜索关键词，或在搜索框粘贴 BV 号、包含 BV 号的链接。链接里的 `?p=2` 可以直接打开第二集。
- 点一下画面显示控件。双击左侧或右侧后退或快进 10 秒，双击中间播放或暂停。可切换全屏、画质、倍速和弹幕。
- 本机收藏和最近 200 条观看记录保存在设备上。重新打开视频时可接着上次的分 P 和进度播放。
- 扫码登录后可读取关注动态、B 站收藏夹和观看历史。登录凭据保存在本机钥匙串。播放器的收藏按钮只修改本机收藏。
- 当前支持 B 站返回的单文件 MP4 流。可用画质取决于视频和账号权限。暂不支持仅提供 DASH 或分段流的视频，也不提供画中画。

## SponsorBlock

默认开启。播放器右上角的「自动跳过」可以查看当前分 P 的标记数量或关闭功能，设置会保存在本机。进度条上的绿色标记代表赞助片段。跳过后点「撤销」可回到跳转前的位置，当前分 P 内再次播放该片段时不会重复跳过。其他赞助片段仍会自动跳过。

数据来自[小电视空降助手社区](https://github.com/BilibiliSponsorBlock/plugin)的[主站](https://github.com/BilibiliSponsorBlock/server_list/blob/main/data/servers.json)。应用向 `bsb.prts.cc` 请求 BV 号的 SHA-256 前四位十六进制字符所对应的候选列表，在本机匹配完整 BV 号和分 P 的 CID。查询不带 B 站 Cookie，不提交观看记录或投票。

只处理 `category=sponsor` 且 `actionType=skip` 的标记，保留片头、片尾和互动提示。没有社区标记时正常播放。查询失败时可在同一菜单重试，不会中断视频。

## 构建

用支持 Swift 6 的 Xcode 打开 `BiliPad.xcodeproj`，选择 `BiliPad` 和 iPad mini（第六代）模拟器运行。无需第三方依赖。真机调试时可在不提交到 Git 的 `Config/Signing.local.xcconfig` 里设置自己的 `DEVELOPMENT_TEAM` 和 `PRODUCT_BUNDLE_IDENTIFIER`。

代码采用 [GPL-3.0-only](LICENSE)。商标和内容归各自权利人所有。本项目与哔哩哔哩官方无关联。来源及改动见 [NOTICE.md](NOTICE.md)。
