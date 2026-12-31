<div align="center">
  <img src="./logo.png" width="112" alt="CyshineMusic Logo">
  <h1>CyshineMusic</h1>
  <p>支持 Android、iOS 和 Windows 的自定义源音乐播放器</p>
  <p>
    <a href="https://github.com/KevinllBin/CyShineMusic"><strong>项目主页</strong></a>
    ·
    <a href="https://github.com/KevinllBin/CyShineMusic/issues">问题反馈</a>
  </p>
  <p>
    <a href="./LICENSE"><img src="https://img.shields.io/badge/License-MIT-yellow.svg" alt="MIT License"></a>
  </p>
</div>

<div align="center">
  <img src="./screenshots/showcase-player.png" width="760" alt="CyshineMusic 播放器展示，蓝色与绿色封面取色界面">
  <br>
  <img src="./screenshots/showcase-lyrics.png" width="760" alt="CyshineMusic 逐字歌词展示，蓝色与粉色歌词界面">
</div>

## 项目简介

CyshineMusic 是一个使用 Flutter 构建的跨平台音乐客户端，提供自定义源管理、音乐检索、下载管理、本地歌曲库和播放器能力。项目重点放在移动端体验、本地媒体整理、歌词展示和 Material 3 界面。

项目不内置或分发任何音乐内容。用户需要自行配置可用的自定义源，并自行确认相关内容来源的合法性。

## 交流群

欢迎加入 QQ 群交流使用问题、功能建议和开发想法：`949229928`。

<div align="center">
  <img src="./screenshots/qq-group.jpg" width="260" alt="CyshineMusic QQ 交流群二维码">
  <br>
  <sub>QQ 群：949229928</sub>
</div>

## 功能特性

- **自定义源**：支持导入、启用、禁用和管理自定义音乐源。
- **音乐检索**：提供关键词搜索、来源筛选和搜索结果分页。
- **下载管理**：支持下载队列、实时进度、完成记录和失败记录。
- **本地歌曲库**：扫描自定义目录，读取本地音频标签，并支持排序、搜索、选择和批量操作。
- **元数据整理**：支持写入歌曲名、歌手、专辑、封面和歌词。
- **歌词体验**：支持逐句歌词、逐字歌词、翻译/音译展示和播放同步。
- **本地播放器**：支持在线播放、本地播放、后台播放、系统媒体通知和耳机按键控制。
- **播放队列**：支持上一首、下一首、随机、循环和播放队列管理。
- **主题外观**：支持浅色、深色、跟随系统、动态取色和自定义主题色。
- **调试工具**：提供应用内日志和基础网络设置，方便定位自定义源或下载问题。

## 截图

<table>
  <tr>
    <td align="center"><img src="./screenshots/discovery.jpg" width="180" alt="发现页的官方排行榜与精选歌单"><br>发现</td>
    <td align="center"><img src="./screenshots/discovery-platforms.jpg" width="180" alt="发现页的音乐平台选择菜单"><br>平台切换</td>
    <td align="center"><img src="./screenshots/rankings.jpg" width="180" alt="音乐排行榜列表"><br>排行榜</td>
    <td align="center"><img src="./screenshots/search-apple-music.jpg" width="180" alt="Apple Music 搜索结果中的艺人和歌曲"><br>Apple Music 搜索</td>
  </tr>
  <tr>
    <td align="center"><img src="./screenshots/playlist-detail.jpg" width="180" alt="在线歌单的封面、简介与歌曲列表"><br>歌单详情</td>
    <td align="center"><img src="./screenshots/playlist-detail-green.jpg" width="180" alt="按歌单封面取色的绿色详情页"><br>歌单封面取色</td>
    <td align="center"><img src="./screenshots/local-songs.jpg" width="180" alt="本地歌曲列表"><br>本地歌曲</td>
    <td align="center"><img src="./screenshots/settings.jpg" width="180" alt="应用设置首页"><br>设置</td>
  </tr>
  <tr>
    <td align="center"><img src="./screenshots/player-disc.jpg" width="180" alt="蓝色播放器的圆形专辑封面"><br>圆形封面</td>
    <td align="center"><img src="./screenshots/player-cover.jpg" width="180" alt="暖色播放器的方形专辑封面"><br>方形封面</td>
    <td align="center"><img src="./screenshots/player-lyrics.jpg" width="180" alt="播放中的逐字歌词与翻译"><br>逐字歌词</td>
    <td align="center"><img src="./screenshots/player-settings.jpg" width="180" alt="播放界面设置与歌词样式调节"><br>播放界面设置</td>
  </tr>
</table>

### 平板视图

<div align="center">
  <img src="./screenshots/player-tablet.jpg" width="760" alt="平板横屏播放器，左侧封面与播放控制，右侧歌词与翻译">
</div>

## 开发环境

- Flutter stable，Dart SDK `>=3.11.4 <4.0.0`
- Android SDK
- Android 真机或模拟器

```powershell
flutter pub get
flutter analyze
flutter test
flutter run
```

仅构建 `arm64-v8a` 发布包：

```powershell
flutter build apk --target-platform=android-arm64
```

构建渠道由当前 Git 分支自动决定：`main` 生成包名
`com.cyshine.music`、应用名“CyshineMusic”的正式版，`dev` 生成包名
`com.cyshine.music.dev`、应用名“CyshineMusic dev”的开发版，两者可同时安装。Release
构建分别使用固定签名；签名文件配置见 `android/signing/README.md`。

构建产物位于：

```text
build/app/outputs/flutter-apk/app-release.apk
```


### iOS 侧载

支持 iOS 15 及以上的 arm64 真机。应用使用 BASS 播放音频，支持锁屏控制和后台播放。

1. 推送到 `main` 分支后，在 [iOS IPA 构建记录](https://github.com/KevinllBin/CyShineMusic/actions/workflows/ios-release.yml) 下载对应提交的构件。解压后可得到未签名的 `.ipa` 和 SHA-256 校验文件。
2. 使用自己的侧载工具对 IPA 及内嵌框架签名并安装。覆盖更新时请保持相同的签名团队和应用标识，避免卸载导致本地文件丢失。
3. 在本地歌曲页选择「从“文件”导入音乐」，也可把音频复制到「文件 → 我的 iPhone 或 iPad → CyShine → Music」后下拉刷新。需要直接扫描其他文件夹时，在「设置 → 下载与目录」添加目录并授权。

发布时，从包含 iOS 工作流的提交推送 `ios-vX.Y.Z` 标签。版本号必须与 `pubspec.yaml` 中加号前的部分一致。工作流会生成带 IPA 和校验文件的 GitHub Release 草稿。测试分支推送不创建 Release。

如需在 Mac 手动构建，安装 Flutter 3.47.9、Xcode、CocoaPods 和 CMake 后，在仓库根目录执行以下命令。

```bash
flutter pub get
bash tools/prepare_ios.sh
flutter build ios --release --no-codesign --no-pub
```

准备脚本从 [BASS 官网](https://www.un4seen.com/bass.html) 获取 iOS SDK 并校验哈希，再用仓库内的 TagLib 源码构建真机库。更换 SDK 时请同时核对版本、校验值和各组件的授权条款。

## 项目结构

```text
lib/
├── main.dart                    # 应用入口与依赖初始化
├── app.dart                     # MaterialApp、主题与全局状态
├── router.dart                  # 页面路由
├── core/
│   ├── api/                     # 网络客户端与通用请求封装
│   ├── models/                  # 音乐、歌词、音质与响应模型
│   ├── music_sources/           # 自定义源管理与运行时
│   ├── sdk/                     # 源适配与解析辅助
│   ├── services/                # 下载、标签、歌词、权限与日志
│   ├── storage/                 # 设置与本地持久化
│   └── ui/                      # 通用 UI 组件
├── features/
│   ├── search/                  # 搜索、来源筛选与音质选择
│   ├── downloads/               # 下载队列与历史记录
│   ├── songs/                   # 本地歌曲库
│   ├── player/                  # 播放器与歌词同步
│   ├── music_sources/           # 自定义源导入与管理
│   ├── playlists/               # 歌单与收藏管理
│   ├── settings/                # 下载、网络和外观设置
│   ├── shell/                   # 应用导航框架
│   └── startup/                 # 启动页
└── theme/                       # Material 3 主题与动效
```

## 贡献

欢迎通过 [Issues](https://github.com/KevinllBin/CyShineMusic/issues) 提交问题或建议，也可以直接发起 Pull Request。提交前请至少运行：

```powershell
flutter analyze
flutter test
```

## 友情链接

- [Linux.do 社区](https://linux.do/)

## 许可证

本项目基于 [MIT License](./LICENSE) 开源。

## 免责声明

本项目仅用于技术研究与学习交流，不提供任何音乐内容，不保证任何自定义源的可用性。使用者应遵守所在地区法律法规、第三方服务条款及著作权要求，并自行承担使用本项目产生的责任。
