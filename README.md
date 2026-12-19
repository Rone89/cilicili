<p align="center">
  <img src="./assets/readme/hero.webp" width="100%" alt="cilicili：原生 SwiftUI 打造的第三方 B 站 iOS / iPadOS 客户端，采用 Liquid Glass 设计语言，支持多形态自适应布局、HLS 硬解播放与 DanmakuKit 弹幕。">
</p>

<p align="center">
  <a href="https://github.com/Rone89/cilicili/releases/latest"><strong>下载未签名 IPA</strong></a>
  &nbsp;&middot;&nbsp;
  <a href="#界面预览">界面预览</a>
  &nbsp;&middot;&nbsp;
  <a href="#快速开始">快速开始</a>
  &nbsp;&middot;&nbsp;
  <a href="#核心体验">核心体验</a>
  &nbsp;&middot;&nbsp;
  <a href="https://t.me/cilicili89">Telegram @cilicili89</a>
  &nbsp;&middot;&nbsp;
  <a href="SUPPORT.md">支持项目</a>
</p>

> 本项目仅用于学习、研究和个人使用，不隶属于哔哩哔哩，也不包含任何账号凭据、签名证书或私有接口密钥。请遵守目标平台服务条款及当地法律法规。

## 界面预览

<p align="center">
  <img src="./assets/readme/showcase-iphone.webp" width="100%" alt="cilicili iPhone 核心界面真实截图：首页推荐、动态信息流、热门搜索、我的与设置。">
</p>

## 多形态与大屏适配

同一套 SwiftUI 代码针对手机竖屏、折叠外屏与平板横屏提供独立布局与导航形态，保留一致的 Liquid Glass 视觉语言与操作手感。

<p align="center">
  <img src="./assets/readme/showcase-adaptive.webp" width="100%" alt="cilicili 多形态自适应截图：iPhone Duo 外屏双列首页与侧边竖向导航，以及 iPad 横屏多列网格首页。">
</p>

## 折叠屏展开态与双栏布局

展开内屏后，横屏自动切换为四列动态网格与「播放器 + 楼中楼评论」双栏并行视图，竖屏提供三列推荐密度与悬浮切换的视频详情页。

<p align="center">
  <img src="./assets/readme/showcase-duo-landscape.webp" width="100%" alt="cilicili 折叠屏展开态横屏截图：四列动态信息流（含直播中头像栏与侧边玻璃栏）与视频双栏播放及独立楼中楼评论面板。">
</p>

<p align="center">
  <img src="./assets/readme/showcase-duo-portrait.webp" width="100%" alt="cilicili 折叠屏展开态竖屏截图：三列推荐首页与带底部悬浮简介/评论切换胶囊的视频详情页。">
</p>

## 每日必看、视频详情与直播间

外屏紧凑场景下保留完整的单手可达右侧竖向 Liquid Glass 操控栏，覆盖推荐、每日必看、视频详情与实时直播间。

<p align="center">
  <img src="./assets/readme/showcase-duo-cover.webp" width="100%" alt="cilicili 折叠外屏四场景截图：外屏推荐首页、每日必看（周报/画像/连刷）、视频详情页与直播间实时弹幕互动。">
</p>

## 应用图标

内置四套可一键切换的图标风格，均提供浅色（Light）、深色（Dark）与色调（Tinted）三组系统变体。

<p align="center">
  <img src="./assets/readme/app-icons.webp" width="100%" alt="cilicili 四套可选应用图标浅色与深色对比：经典精修（Classic）、液态播放（Play Glass）、灵动萌颜（Kawaii）、怀旧原版（Legacy）。">
</p>

## 快速开始

### 1. 直接获取安装包

前往 [GitHub Releases](https://github.com/Rone89/cilicili/releases/latest) 下载最新的未签名 `.ipa`，使用你惯用的第三方签名工具完成签名后安装到 iOS / iPadOS 设备。

### 2. 本地编译运行

**环境要求**：macOS、Xcode 26.5 或更新版本、iOS 26.1+（工程启用了 Swift Approachable Concurrency 与默认 `MainActor` 隔离）。

1. 克隆仓库后使用 Xcode 打开 `bili.xcodeproj`。
2. 选择 `bili` scheme 及目标模拟器或设备，点击运行即可。

### 3. 构建未签名 IPA

如需自行打包未签名 Release 安装包：

```bash
zsh Scripts/build-release-unsigned-ipa.sh
```

产物将输出至 `build/release-unsigned-ipa/bili-release-unsigned.ipa`。仓库内的 `.github/workflows/unsigned-ipa.yml` 也会在版本 Tag 或手动触发时自动构建该产物。

<details>
<summary>本地签名配置（可选）</summary>

仓库不保存个人 Team ID、发布 Bundle ID、Provisioning Profile 或证书路径。如需本地真机或发布签名，可从模板复制被 `.gitignore` 忽略的本地配置（构建未签名 IPA 无需此步骤）：

```bash
cp Config/Signing.local.xcconfig.example Config/Signing.local.xcconfig
cp Config/Signing.local.env.example Config/Signing.local.env
```

`Signing.local.xcconfig` 供 Xcode Release 配置使用，`Signing.local.env` 供本地签名脚本读取。

</details>

## 核心体验

<p align="center">
  <img src="./assets/readme/experience-flow.svg" width="100%" alt="cilicili 四阶段体验链路：01 浏览与发现、02 流畅播放、03 弹幕与评论、04 多端与隐私。">
</p>

- **原生设计语言**：全面遵循 Apple HIG，支持 Liquid Glass 浮动底栏与操作按钮、原生滚动边缘效果，适配 iPhone、iPad 与折叠外屏，并提供 4 套浅/深/色调应用图标。
- **浏览与发现**：首页支持双列/单列切换、App/Web 双源推荐与上传时间补全，内置每日必看（周报、画像与一键连刷）；动态支持等高网格、瀑布流与经典列表三种模式，支持 UP 主筛选、图文九宫格、转发与专栏阅读；搜索覆盖热搜词及关键词、时长、播放量、点赞率筛选。
- **播放、直播与投屏**：基于原生 HLS Bridge 播放，支持 AV1 / HEVC / H.264 硬解与多线路 CDN 测速切换，内置 SponsorBlock 片段跳过、后台音频、画中画（PiP）、AirPlay / DLNA 投屏及直播间观看。
- **弹幕与评论区**：集成 DanmakuKit 弹幕渲染与实时发送；评论区支持树状/线性楼中楼、富文本表情与时间戳跳转。
- **多账号与隐私安全**：支持短信验证码、扫码与网页登录，可为视频取流、动态取流与互动独立指定账号；提供无痕模式与游客推荐模式，所有登录凭据仅保存在本机 Keychain。

> 仓库不提交 `.ipa`、`.dSYM`、签名证书、Provisioning Profile、`.env` 或本地签名配置；如 fork 或二次开发，请留意勿引入个人账号、Token 或本地路径。

## 致谢

感谢以下开源项目与社区实现带来的启发与支持：

- [PiliPlus](https://github.com/bggRGjQaUbCoE/PiliPlus)
- [PiliPod](https://github.com/BPTPW/PiliPod)
- [DanmakuKit](https://github.com/qyz777/DanmakuKit)

## 许可证

本项目采用 [GNU General Public License v3.0](LICENSE)（GPL-3.0-only）开源。你可以在遵守协议的前提下学习、复制、修改和分发本项目代码；分发修改版本或基于本项目的作品时，需保留版权与许可声明，并以同一协议开放对应源代码。引用或参考的第三方项目保留各自版权与许可。

## 支持项目

cilicili 的源码完全免费开放、无付费门槛，但日常开发、调试与适配消耗的 AI Token 不会自己续费。如果这个项目确实帮到了你，欢迎通过 Star、反馈问题、分享或自愿赞助来支持它继续变好；不赞助也完全没关系。

Support is always optional. If cilicili makes watching videos a little smoother, a Star, an Issue, a share, or a small voluntary contribution all help keep it going.

**[查看支持方式与微信 / 支付宝收款码 →](SUPPORT.md)**
