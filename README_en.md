# KariBili

KariBili is a third-party Bilibili client for Apple Watch, maintained as a fork of the open-source MeowBili project. It focuses on polishing the watch experience: browsing, playback, danmaku, comments, offline downloads, and watchOS-specific gesture and Digital Crown behavior.

> This project is not affiliated with Bilibili. All videos, danmaku, comments, and other content belong to Bilibili and their creators. Use it for learning and personal use only.

## Features

- Recommendations, trending, dynamics, search, following, and favorites
- Video details, multi-part videos, comments, and related videos
- Like, coin, favorite, and long-press triple action
- Online playback and offline cached playback
- Danmaku from official endpoints, official HTML5 sources, and third-party parsers
- Double-tap seek and long-press 2x speed on the outer screen edge
- User profiles, followers, favorite folders, and Watch Later
- Self-hosted Cloudflare Worker API endpoint

## watchOS Notes

This branch includes a custom horizontal pager, reliable Digital Crown handoff after page changes, gesture-conflict handling, unified online/offline players, segmented danmaku loading, and tuned long-press and list gestures.

## Repository Layout

| Path | Description |
| --- | --- |
| `MeowBili/` | Main app source, including watchOS UI and players |
| `SharedCode/` | Shared models and client logic |
| `MeowWidget/` | Widget extension |
| `SafariExtension/` | Safari extension |
| `cloudflare-worker/` | Self-hosted API worker and admin panel |
| `codemagic.yaml` | Cloud workflow for unsigned IPA builds |
| `package_ipa.py` | Packages an xcarchive into an IPA |
| `ci/build-number.py` | Automatically updates the build number |

## Building

Requirements: macOS and Xcode 26.4 or later.

Open `DarockBili.xcodeproj` in Xcode, then select the `MeowBili` scheme and the `Darock Alternative` configuration. To create an unsigned archive from the command line:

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

The `ios-unsigned` workflow in `codemagic.yaml` builds an unsigned IPA and packages it with `package_ipa.py`.

## Build Numbers

`ci/build-number.py` updates `.build-number.json` before release builds. Commits tagged `Build-Bump: 1` count as fixes, while `Build-Bump: 10` counts as a new feature.

## License

Licensed under GNU General Public License v3.0; see `LICENSE`. KariBili is based on MeowBili by Darock-Studio: <https://github.com/Darock-Studio/Darock-Bili>.
