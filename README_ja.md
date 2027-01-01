# カリビリ（KariBili）

KariBili は、オープンソースの MeowBili をベースにメンテナンスしている Apple Watch 向けのサードパーティ Bilibili クライアントです。ウォッチ上での閲覧、再生、弾幕、コメント、オフライン再生に加え、watchOS ならではのジェスチャーやデジタルクラウン周りの操作を重点的に改善しています。

> 本プロジェクトは Bilibili 公式とは関係ありません。動画、弾幕、コメントなどのコンテンツはすべて Bilibili および各クリエイターに帰属し、学習および個人利用のみを目的としています。

## 主な機能

- おすすめ、急上昇、動態、検索、フォロー、お気に入り
- 動画詳細、分割パート、コメント、関連動画
- いいね、コイン、お気に入り、長押しによる三連操作
- オンライン再生とオフラインキャッシュ再生
- 公式 API、公式 HTML5 ソース、外部解析ソースからの弾幕読み込み
- ダブルタップでシーク、画面端の長押しで 2 倍速
- ユーザーページ、フォロー・フォロワー、お気に入りフォルダ、後で見る
- セルフホスト型 Cloudflare Worker API

## watchOS 向けの調整

独自の横スワイプページャー、ページ切り替え後のデジタルクラウン制御、ジェスチャー競合の抑制、オンライン・オフライン再生画面の統一、分割弾幕取得、長押し判定やリスト操作の調整などを含みます。

## ディレクトリ構成

| パス | 内容 |
| --- | --- |
| `MeowBili/` | メインアプリ（watchOS UI とプレーヤーを含む） |
| `SharedCode/` | 共通モデルとクライアント処理 |
| `MeowWidget/` | ウィジェット拡張 |
| `SafariExtension/` | Safari 拡張 |
| `cloudflare-worker/` | セルフホスト API と管理画面 |
| `codemagic.yaml` | 未署名 IPA をクラウドビルドする設定 |
| `package_ipa.py` | xcarchive を IPA にまとめるスクリプト |
| `ci/build-number.py` | Build 番号を自動更新するスクリプト |

## ビルド

必要環境：macOS、Xcode 26.4 以上。

`DarockBili.xcodeproj` を Xcode で開き、`MeowBili` Scheme と `Darock Alternative` Configuration を選択してビルドします。コマンドラインで未署名アーカイブを作る場合：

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

`codemagic.yaml` の `ios-unsigned` ワークフローでは、ビルド後に `package_ipa.py` で `KariBili-unsigned.ipa` を生成します。

## Build 番号

`ci/build-number.py` が `.build-number.json` をもとに Build 番号を更新します。修正は `Build-Bump: 1`、新機能は `Build-Bump: 10` として加算されます。

## ライセンス

GNU General Public License v3.0（`LICENSE` を参照）。KariBili は Darock-Studio による MeowBili をベースにしています：<https://github.com/Darock-Studio/Darock-Bili>
