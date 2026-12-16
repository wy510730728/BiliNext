<p align="center">
  <img src="docs/images/icon.png" width="128" alt="BiliNext 图标">
</p>

<h1 align="center">BiliNext</h1>

<p align="center">使用 SwiftUI 与 AppKit 构建的原生 macOS 哔哩哔哩客户端。</p>

<p align="center">
  <strong>简体中文</strong> · <a href="README.ja.md">日本語</a>
</p>

<p align="center">
  <a href="#安装">安装</a> ·
  <a href="docs/DEVELOPMENT.md">本地开发</a> ·
  <a href="LICENSE">GPL-3.0</a>
</p>

BiliNext 将视频浏览、播放、弹幕、字幕阅读和消息整合在原生 Mac 窗口中，支持多标签播放、系统媒体控制与本地续播。主播放器采用 libmpv，界面使用 SwiftUI 与 AppKit 实现。

本项目是独立开发的第三方客户端，与哔哩哔哩官方无关联。本仓库派生自 [nickxudotme/BiliNext](https://github.com/nickxudotme/BiliNext)，在其基础上增加了消息中心、私信发送和更多快捷键等功能。

## 安装

支持 **Apple Silicon（M 系列芯片）**，需要 **macOS 26 或更新版本**。目前通过源码构建本机安装包（.pkg）安装。

> 上游的 Homebrew cask（`nickxudotme/tap/bilinext`）安装的是上游发布版，不包含本仓库新增的消息中心、快捷键等功能；如已通过它安装，请先执行 `brew uninstall nickxudotme/tap/bilinext`。

1. 准备构建环境：完整的 Xcode（仅有 Command Line Tools 无法编译 SwiftUI 宏）与 [Homebrew](https://brew.sh/)，然后安装依赖：

   ```sh
   brew install mpv pkgconf
   ```

2. 获取源码并生成安装包：

   ```sh
   git clone https://github.com/wy510730728/BiliNext.git
   cd BiliNext
   BILINEXT_VERSION=0.1.4 BILINEXT_BUILD_NUMBER=4 bash scripts/build-pkg.sh
   ```

   完成后生成 `dist/BiliNext-<版本>-arm64.pkg` 并打印 SHA-256。版本号可按需修改（三段数字，build number 为整数）。

3. 双击该 .pkg，按提示将 BiliNext 安装到「应用程序」。安装包未签名、未经 Apple 公证：如果 macOS 阻止打开，请在 Finder 中右键选择「打开」，或在「系统设置 › 隐私与安全性」中允许。

4. 从「应用程序」打开 BiliNext，扫码登录即可使用需要账号的功能。

应用直接链接 Homebrew 的 mpv，安装包不含 mpv 及其运行库；安装前会检查 `/opt/homebrew/opt/mpv`，缺少时拒绝安装。请勿卸载 Homebrew 的 mpv。登录状态保存在系统钥匙串中，由于采用 ad-hoc 签名，重新安装或升级后可能需要再次授权钥匙串访问。

## 更新与卸载

更新：在源码目录拉取最新代码后，重新构建并安装 .pkg（会覆盖「应用程序」中的旧版本）。

```sh
git pull
BILINEXT_VERSION=<新版本> BILINEXT_BUILD_NUMBER=<新编号> bash scripts/build-pkg.sh
```

卸载：将「应用程序」中的 BiliNext 移到废纸篓。如需同时清除本地数据，删除 `~/Library/Application Support/BiliNext`（标签与播放位置等），并在「钥匙串访问」中删除 BiliNext 的登录项。下载的视频保存在 `~/Downloads/BiliNext`，不会自动删除。

## 功能

### 浏览与收藏

- 首页推荐、热门、排行榜，关键词与 BV／视频链接搜索。
- 关注动态、关注直播，番剧、国创、纪录片、电影和电视剧索引。
- UP 主个人页、投稿、合集、系列及关注操作。
- 收藏夹管理、稍后再看、云端历史，以及视频和评论点赞、投币入口。
- 评论最热／最新排序、树状回复、分页与回复定位。
- 在评论面板底部发表文字评论，或点击任意评论的「回复」进行回复；发布后直接显示在列表或回复详情中。输入框旁的表情按钮可插入哔哩哔哩表情（含颜文字），表情列表与网页评论框相同，为当前账号已添加的表情包。发送失败时保留草稿，结果不明时不会自动重发。

### 消息中心

- 侧栏「消息」入口（需登录），显示私信与通知的未读总数，每 2 分钟及刷新时更新。
- 私信：会话列表（含置顶、粉丝团与系统账号）与消息记录，可显示文字、图片、视频分享（点击在应用内打开）和通知卡片。
- 底部输入框发送文字私信，可通过表情按钮插入哔哩哔哩表情，消息中的表情以图片显示；失败时保留草稿并显示服务端原因，结果不明时不会自动重发。
- 点击会话时将已显示的消息标记为已读，可在「设置」中关闭「打开会话时标记为已读」。
- 回复我的、@我的、收到的赞和系统通知列表，各自显示未读数，点击可打开对应视频或 UP 主空间。

### 播放与弹幕

- 多标签播放、后台打开、关闭撤销、标签恢复与本地续播。
- 清晰度、倍速、音量、视频编码与音轨偏好，支持分 P／合集自动连播。
- 剧场与全屏模式，可调整或隐藏的播放信息栏。
- 接入系统「正在播放」，支持媒体键、耳机按键和系统播放进度控制。
- 滚动、顶部与底部弹幕，支持字号、透明度、显示区域、速度和关键词过滤。
- 直播播放、实时聊天弹幕、暂停与重连。
- 当前分 P 的单段 MP4 下载、进度显示、取消与重试。

### 字幕阅读

- 字幕脚本搜索、逐句／段落阅读、跟随播放、点击跳转与全文复制。
- [双语字幕](docs/BILINGUAL-SUBTITLES.md)：同时显示两条现有字幕轨，各自按时间同步，默认保留源字幕换行。
- [智能字幕](docs/SMART-SUBTITLES.md)：本机识别画面硬字幕，在重复时自动隐藏软字幕，并支持手动调整。

### 快捷键

- 播放：空格播放／暂停，← → 快进快退（长按 → 倍速），↑ ↓ 音量，F 全屏，D 弹幕，M 静音，回车显示／隐藏右侧详情面板。
- 互动：Q 点赞（长按一键三连）、W 投币、E 收藏、G 关注、T 稍后再看。
- 窗口与标签：⌘L 搜索，⌘1～⌘9 切换标签，⌘W／⇧⌘T 关闭／恢复标签，⌘R 刷新当前页面，⌃⌘S 固定侧栏，⌘` 临时显示／隐藏未固定的侧栏（按物理按键识别，不受日文等输入法影响），⌥⌘P 窗口置顶，⌥⌘M 小窗播放，⌘J 下载管理。
- 完整列表见应用内「设置 › 快捷键」。

## 当前限制

BiliNext 仍在持续开发，尚未覆盖官方客户端的全部功能。

- 清晰度和番剧播放受实际视频源、账号权限及地区限制影响。默认请求 1080P，有源且有权限时可选择 4K。
- 已登录账号的原生普通视频播放支持云端历史同步；番剧和可选官方播放器核心的历史上报尚未覆盖。
- 暂不支持发送图片私信、撤回私信、回复或点赞通知，以及投稿、发布动态、带图片的评论、删除评论与弹幕发送。
- 暂不支持 HDR／杜比画面、DASH 分轨下载合并、下载断点续传、DLNA 和 WebDAV。
- 可选的本机官方播放器核心需要已安装兼容的哔哩哔哩官方客户端，其代码不包含在 BiliNext 中。详见 [官方播放器说明](docs/OFFICIAL-CLIENT-PLAYER.md)。

更完整的功能覆盖与待办见 [功能清单](docs/PILIPLUS-MIGRATION.md) 和 [功能规格（日文）](docs/FUNCTIONAL-SPEC.ja.md)，已完成的检查与实测范围见 [当前验证状态](docs/VALIDATION.md)。

## 开发与贡献

后续开发与发布以本仓库的 Swift 应用为准。欢迎通过 [Issues](https://github.com/wy510730728/BiliNext/issues) 反馈问题或提出建议；报告播放问题时，请提供系统版本、应用版本、视频 BV 号及复现步骤，避免提交 Cookie、登录凭据或其他账号敏感信息。

- [本地构建与测试](docs/DEVELOPMENT.md)
- [贡献约定](CONTRIBUTING.md)
- [发布流程](docs/RELEASE.md)
- [libmpv 播放内核](docs/MPV-PLAYBACK.md)
- [渲染与性能](docs/RENDERING-PERFORMANCE.md)

接口与功能实现参考了 [PiliPlus](https://github.com/bggRGjQaUbCoE/PiliPlus)、[bilibili-api](https://github.com/Nemo2011/bilibili-api) 和 BBHouse 等项目；研究记录见 [参考项目清单](docs/REFERENCE-STUDY-2026-10.md)。

## 许可证

BiliNext 源码采用 [GNU GPL v3](LICENSE)。第三方组件及其许可证说明见 [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md)。
