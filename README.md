# 咔哩喵哩（Kari-Bili）
<img width="128" height="128" alt="Kari-Bili_Light" src="https://github.com/user-attachments/assets/9379426e-172c-4463-87f1-42633801e229" /> <img width="128" height="128" alt="Kari-Bili_Dark" src="https://github.com/user-attachments/assets/f36dfd4f-4166-4f3a-80d1-c92100e304ed" />

咔哩喵哩是面向 Apple Watch 的第三方哔哩哔哩客户端，基于开源的喵哩喵哩（MeowBili）的非官方分支。

咔哩喵哩主要使用Deepseek V4.1 Flash模型开发，重点打磨手表端的浏览、播放、弹幕、评论与离线缓存体验，并针对 watchOS 的手势、表冠和播放器交互做了大量修补。目前在开发初期，开发者十分需要用户的反馈，以便及时修改内容。

> 本项目与哔哩哔哩官方没有关联，所有视频、弹幕、评论等内容均来自哔哩哔哩及相应创作者，仅供学习与个人使用。

## 特色功能概览

- 推荐流、热门、动态、搜索、关注与收藏
- 视频详情、分P、评论、相关推荐
- 点赞、投币、收藏与长按三连
- 在线播放器与离线缓存播放
- 视频与弹幕解析：支持官方及非官方解析源
- 双击快退/快进、播放器外侧长按 2 倍速
- 用户主页、关注/粉丝、收藏夹与稍后再看
- 使用自建 KariBili-API

## watchOS 适配

这个分支对 Apple Watch 做了较完整的专门调整，作为用户层面改良优化了原喵哩喵哩手表客户端

## 安装方式

(推荐)1.在电脑上使用Watchbridge等软件使用AppleID签名安装Release页发布的.ipa安装包

2.使用支持iOS、watchOS的证书安装Release页发布的.ipa安装包

## 本地编译源码

环境要求：macOS、Xcode 26.4 或更高版本。
用 Xcode 打开 `DarockBili.xcodeproj`，选择 `MeowBili` Scheme 和 `Darock Alternative` Configuration 即可编译；也可以使用下方命令生成未签名归档：

```bash
xcodebuild archive \
  -project DarockBili.xcodeproj \
  -scheme MeowBili \
  -configuration "Darock Alternative" \
  -destination "generic/platform=iOS" \
  -archivePath KariBili.xcarchive \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY=""
```

仓库中的 `codemagic.yaml` 提供了可直接运行的 `ios-unsigned` 工作流，构建完成后会通过 `package_ipa.py` 输出 `KariBili-unsigned.ipa`。

## Build 号

工程使用 `ci/build-number.py` 维护 Build 号，记录在 `.build-number.json` 中：修复类提交按 `Build-Bump: 1` 累计，新功能类提交按 `Build-Bump: 10` 累计；出包前运行脚本并提交更新即可。

## 开源协议

本项目沿用 GNU General Public License v3.0（见 `LICENSE`）。上游喵哩喵哩项目由 Darock-Studio 开发，原始仓库为 <https://github.com/Darock-Studio/Darock-Bili>。
