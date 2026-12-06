# cilicili

cilicili 是一个使用原生 SwiftUI 开发的第三方 B 站 iOS / iPadOS 客户端项目，遵循 Apple Human Interface Guidelines（HIG），专注于轻量流畅的浏览、动态、视频播放与弹幕评论体验。

> 本项目仅用于学习、研究和个人使用。项目不隶属于哔哩哔哩，也不包含任何账号凭据、签名证书或私有接口密钥。请遵守目标平台服务条款和当地法律法规。

官方 Telegram 频道：[@cilicili89](https://t.me/cilicili89)

## 界面预览

### iPhone 核心界面

| 首页推荐 | 动态信息流 | 搜索 | 我的与设置 |
| :---: | :---: | :---: | :---: |
| <img src="assets/screenshots/home.png" width="210" alt="首页推荐" /> | <img src="assets/screenshots/dynamic.png" width="210" alt="动态信息流" /> | <img src="assets/screenshots/search.png" width="210" alt="搜索" /> | <img src="assets/screenshots/mine.png" width="210" alt="我的与设置" /> |

### 多形态与大屏适配

| iPhone Duo 外屏首页 | iPad 横屏多列首页 |
| :---: | :---: |
| <img src="assets/screenshots/home-duo-cover.png" width="240" alt="iPhone Duo 外屏首页" /> | <img src="assets/screenshots/home-ipad-landscape.png" width="460" alt="iPad 横屏首页" /> |

## 核心特性

- **原生 iOS 设计语言**：全面对齐 Apple HIG，支持 Liquid Glass 浮动底栏与操作按钮、原生滚动边缘效果、自适应布局（iPhone / iPad / 折叠大屏）。
- **首页推荐与搜索**：支持双列/单列切换、App/Web 双源推荐、上传时间流式补全、热门搜索、关键词与时长/播放量/点赞率过滤。
- **动态信息流**：支持等高网格（默认）、瀑布流与经典列表三种模式，支持 UP 主筛选、图文九宫格、转发与专栏阅读。
- **视频详情与评论区**：支持原生 HLS Bridge 播放、AV1/HEVC/H.264 硬解与多线路 CDN 测速切换、树状/线性楼中楼评论、富文本与时间戳跳转、实时发送弹幕与 Metal/DanmakuKit 弹幕渲染。
- **多账号与隐私安全**：支持短信验证码、扫码与网页登录，支持多账号独立分配视频取流、动态取流与互动身份；支持无痕模式、游客推荐模式；所有凭据均保存在本地 Keychain。

## 环境要求

- macOS + Xcode 26.5 或更新版本
- iOS 26.1+
- Swift 6 工具链（已启用 Approachable Concurrency 与默认 MainActor 隔离）

## 本地运行

使用 Xcode 打开 `bili.xcodeproj`，选择 `bili` scheme 后即可运行；也可通过命令行构建：

```bash
python3 Scripts/build-cache.py run -- xcodebuild \
  -project bili.xcodeproj \
  -scheme bili \
  -configuration Debug \
  -sdk iphonesimulator \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro Max' \
  build
```

命令行构建、真机安装与 IPA 脚本共用按 Xcode 主版本隔离的增量缓存，详见 [构建缓存说明](docs/build-cache.md)。本地真机签名安装流程见 [本地真机开发说明](docs/local-device-development.md)（`make device-install`）。

## 构建未签名 IPA

未签名 IPA 适合上传到 GitHub Release 或交给第三方签名工具继续处理：

```bash
zsh Scripts/build-release-unsigned-ipa.sh
```

产物输出至 `build/release-unsigned-ipa/bili-release-unsigned.ipa`。

## GitHub Actions

- Pull Request 与主分支推送会执行模拟器编译、单元测试与增量格式检查。
- `.github/workflows/unsigned-ipa.yml` 在版本 Tag 或手动触发时自动构建 Release 未签名 IPA。

## 本地签名配置

仓库不保存个人 Team ID、发布 Bundle ID、Provisioning Profile 或证书路径。本地真机和发布签名通过以下被 `.gitignore` 忽略的文件配置：

```bash
cp Config/Signing.local.xcconfig.example Config/Signing.local.xcconfig
cp Config/Signing.local.env.example Config/Signing.local.env
```

`Signing.local.xcconfig` 供 Xcode Release 配置使用，`Signing.local.env` 供签名与真机安装脚本读取。构建未签名 IPA 不需要这些文件。

## 隐私与安全

- 仓库不提交 `.ipa`、`.dSYM`、签名证书、Provisioning Profile、`.env` 或本地签名配置文件。
- 登录态仅保存在本机 Keychain，不应提交到 Git。
- 如需 fork 或二次开发，请自行检查是否引入了个人账号、Token、证书或本地路径。

## 致谢

感谢以下开源项目与社区实现带来的启发和支持：

- [PiliPlus](https://github.com/bggRGjQaUbCoE/PiliPlus)
- [PiliPod](https://github.com/BPTPW/PiliPod)
- [DanmakuKit](https://github.com/qyz777/DanmakuKit)

## 许可证

本项目采用 [GNU General Public License v3.0](https://www.gnu.org/licenses/gpl-3.0.html)（GPL-3.0-only）开源。你可以在遵守协议的前提下学习、复制、修改和分发本项目代码；分发修改版本或基于本项目的作品时，需要保留版权与许可声明，并以同一协议开放对应源代码。

发布源码或二进制产物时，请按 GPLv3 要求一并提供对应源代码、许可文本和必要的构建说明。

本项目引用或参考的第三方项目保留各自版权与许可，使用时请同时遵循对应项目的开源协议和服务条款。

## Support / 支持

CiliCili 的源码可以免费阅读、使用和改造，但开发、调试和持续维护用掉的 AI Token 并不会自己续费。如果这个项目确实帮到了你，欢迎通过 Star、反馈、分享，或自愿赞助来支持它继续慢慢变好；不赞助也完全没关系，每一种支持都很珍贵。

Support is always optional. If CiliCili saves you a little time or makes watching videos more comfortable, a Star, an Issue, a share, or a small contribution all help keep the project moving.

[查看支持方式与微信 / 支付宝收款码](SUPPORT.md)
