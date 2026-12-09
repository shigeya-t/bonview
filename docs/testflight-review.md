# TestFlight 外部テストの審査（Beta App Review）の準備

App Store への申請は [app-store-review.md](app-store-review.md) にまとめています（審査メモ・デモ映像・App のプライバシーはこのページと共通）。

一般向けの招待リンク（外部テスター）を出すには、ビルドごとではなく**バージョンごとに最初の 1 回** Beta App Review が必要です。
内部テスター（App Store Connect のチームメンバー）だけなら審査は不要です。

## 1. ビルド（リポジトリ側）

- [x] `ITSAppUsesNonExemptEncryption = NO`（`iOS/BonView/Info.plist`）。暗号化は使っていないので、輸出コンプライアンスの質問はアップロード時に自動で済みます。
- [x] プライバシーマニフェスト `iOS/BonView/PrivacyInfo.xcprivacy`：トラッキングなし、収集データなし、Required Reason API（UserDefaults `CA92.1`、ファイルの日時 `C617.1`、起動からの時間 `35F9.1`）。ほかの種類の API を使うようになったら追記します（未記載だとアップロード後に ITMS-91053 のメールが来ます）。
- [x] `NSLocalNetworkUsageDescription`、`UIBackgroundModes = audio`（バックグラウンドでの音声再生とピクチャ・イン・ピクチャ）。
- [x] 広告（Google AdMob のバナー）：`GADApplicationIdentifier`、`SKAdNetworkItems`、`NSUserTrackingUsageDescription`（App Tracking Transparency）。起動時に Google の同意確認（UMP）→ ATT の順に聞いてから広告を読み込みます。SDK 自体のプライバシーマニフェストは SDK に同梱されています。
- [ ] 本番の AdMob ID を `iOS/AdMob.local.xcconfig`（コミットしない）に書く。無いとテスト広告のまま（Debug ビルドは常にテスト広告）。AdMob の「プライバシーとメッセージ」で、GDPR の同意メッセージと（必要なら）IDFA の説明メッセージを作成・公開する。
- [ ] App Store Connect の「App のプライバシー」を広告に合わせて更新する（下の 7.）。
- [x] アプリアイコン 1024×1024（アルファなし）。
- [ ] `iOS/project.yml` と `macOS/Resources/Info.plist` のバージョン・ビルド番号を上げ、Xcode の Product > Archive → Distribute App → App Store Connect でアップロード（`DEVELOPMENT_TEAM=… GENERATE_ONLY=1 scripts/build_ios.sh` で `.xcodeproj` を作ってから）。
- [ ] 処理が終わったら、App Store Connect の TestFlight でビルドに ITMS の警告が出ていないことを確認。

## 2. App Store Connect：TestFlight > テスト情報（Test Information）

| 項目 | 入力内容 |
|---|---|
| ベータ版 App の説明 | 下の「ベータ版の説明」 |
| フィードバックのメールアドレス | 受け取れるアドレス |
| マーケティング URL | `https://github.com/shigeya-t/bonview` |
| プライバシーポリシーの URL（外部テストで必須） | `https://github.com/shigeya-t/bonview/blob/main/docs/privacy.md` |
| ベータ版 App Review 情報：連絡先 | 氏名・電話番号・メール（審査担当からの連絡用。公開されません） |
| サインインが必要 | **オフ**（アカウントはありません） |
| App 内に広告がある | **はい**（Google AdMob のバナー） |
| 審査メモ | 下の「Review Notes」 |

各言語のテスト内容（What to Test）は、ビルドごとに「テストしてほしいこと」に書きます。

## 3. 審査用のデモ映像

審査担当者は BonDriver サーバーを持っていないので、アプリ内の「TS ファイルを再生」で確認してもらいます。
放送を録画したファイルは使わず（権利と B-CAS の問題）、テスト映像を生成します。

```bash
scripts/make_demo_ts.py build/review/BonView-demo.ts --seconds 30 --captions --schedule-days 1 --start 2026-12-07T19:00
```

約 64 MB（MPEG-2 1440×1080i + AAC、ARIB の SDT / EIT（番組表 1 日分）/ TOT、字幕と文字スーパー）。
v0.1.12 のリリースにアセットとして添付済みです（ログインなしでダウンロードできます）：
<https://github.com/shigeya-t/bonview/releases/download/v0.1.12/BonView-demo.ts>（SHA-256 `c7bb9651c3c089da828ec5fc5bb975a8fb5a424c969a42427c504f07a90b367d`）。
そのリリースを消すとリンクが切れるので、作り直したときは新しいリリースに添付して、審査メモの URL も変えます。
（`.ts` はリポジトリにはコミットしません。）

## 4. ベータ版の説明（日本語）

> BonView は、LAN 上の BonDriverProxy(Ex) / BonDriverTunnel サーバー（Windows / Linux）に接続して、日本の地上デジタル・BS・CS 放送を iPhone / iPad で視聴するアプリです。チューナーやスクランブル解除はサーバー側で行います。チャンネルスキャン、番組表、字幕・文字スーパー、音声の切り替え、バックグラウンド再生とピクチャ・イン・ピクチャ、iCloud での設定・番組表の共有に対応しています。録画した TS ファイルの再生もできます。
> 利用には、自分で用意した BonDriverProxy(Ex) または BonDriverTunnel サーバーが必要です。

## 5. Review Notes（英語、審査メモにそのまま貼る）

```text
BonView is a client for the user's own TV tuner server. It connects over the home LAN to a
BonDriverProxy(Ex) or BonDriverTunnel server (open-source software running on the user's Windows/Linux
PC with a Japanese ISDB-T/S tuner) and plays the MPEG-2 transport stream it sends. The app has no tuner
support, provides no TV content, does not connect to the internet for content, does no descrambling
(that happens on the user's server), and has no accounts or in-app purchases. It shows a Google AdMob
banner at the bottom of the screen (not in full screen).

Because a reviewer will not have such a server, please test with the demo stream below, which plays
through exactly the same pipeline (demuxing, decoding, programme information, captions, programme guide):

1. On the device, download the demo file in Safari and save it to Files:
   https://github.com/shigeya-t/bonview/releases/download/v0.1.12/BonView-demo.ts
   (about 64 MB; a generated test pattern with a tone — no broadcast footage)
2. Open BonView. Tap "設定を開く" (Open settings) in the video area, or the gear button in the row of
   controls below the video.
3. In Settings, scroll to "ファイル" (File), tap "TSファイルを再生…" (Play TS file…) and pick
   BonView-demo.ts (Browse > On My iPhone / Downloads).
4. The test pattern plays with a tone, captions at the bottom and a superimposed news line at the top.
   The "番組" (Programme) tab shows the current and next programme sent in the stream.
5. Rotate to landscape or tap the full-screen button for full-screen playback. Going to the Home Screen
   while playing continues the audio and shows the video in Picture in Picture.

Permissions:
- Local Network: used only to connect to the server address the user enters (Settings > server list).
- Background audio (UIBackgroundModes audio): keeps the TV audio playing when the app is in the
  background or the screen is locked; Control Center can pause or change channels.
- App Tracking Transparency: asked once at first launch (after Google's consent form where one is
  required) so that AdMob may show personalised ads. Declining only makes ads non-personalised;
  every feature works either way.

The UI is in Japanese only (the app is for Japanese digital TV).
Source code: https://github.com/shigeya-t/bonview
Privacy: the developer collects no data; settings and guide data stay on the device or the user's own
iCloud. The Google Mobile Ads SDK collects data for advertising as described in the privacy policy.
```

## 6. 審査で指摘されやすい点

- **2.1（審査できない）**：サーバーがないと何もできないと判断されることがあります。デモ映像の URL と手順を必ず書き、必要なら操作の画面収録（動画）の URL も追加します。
- **5.2.3（第三者の映像の取得）**：利用者が自分で受信した放送を自分の端末で見るためのクライアントで、アプリ自体はコンテンツを提供しない・ダウンロードしないことを審査メモで明記しています。
- **4.2（最小限の機能）**：サーバー登録・スキャン・番組表・字幕・PiP など、アプリ側の機能が多いことは説明に書いています。
- **ライセンス**：FFmpeg（LGPL 2.1）は動的フレームワークとして同梱し、ライセンスと入手先は設定 > ライセンスに表示しています。

## 7. App Store Connect：App のプライバシー（広告）

ビルドに入っている SDK のプライバシーマニフェスト（`PrivacyInfo.xcprivacy`）の申告どおりに答えます。Apple はビルドのプライバシーレポートをこのマニフェストから作るので、これと食い違わないようにします。
Google の案内（https://developers.google.com/admob/ios/privacy/data-disclosure）は文章での説明で、関連付けやトラッキングの有無はマニフェストのほうが正確です。
SDK の版で変わるので、SDK を上げたら提出前にアーカイブから読み直します：

```bash
for f in $(find build/ios/BonView.xcarchive -name PrivacyInfo.xcprivacy); do echo "== $f"; plutil -p "$f" | grep -E 'NSPrivacyCollectedDataType"|Linked|Tracking"|Purpose[A-Z]'; done
```

Google Mobile Ads SDK 13.13 と UMP SDK の申告（App Store Connect に入力済み、2026-12-09）：

| データの種類 | 用途 | ユーザーに関連付け | トラッキング |
|---|---|---|---|
| ID：デバイス ID（IDFA。ATT で許可した場合） | 第三者の広告、デベロッパの広告、分析 | はい | はい |
| 位置情報：おおよその場所 | 第三者の広告、デベロッパの広告、分析、App の機能（UMP） | はい | いいえ |
| 使用状況データ：製品の操作 | 第三者の広告、デベロッパの広告、分析、App の機能（UMP） | はい | いいえ |
| 使用状況データ：広告データ | 第三者の広告、デベロッパの広告、分析 | はい | いいえ |
| 診断：クラッシュデータ | 分析 | いいえ | いいえ |
| 診断：パフォーマンスデータ | 第三者の広告、デベロッパの広告、分析、App の機能（UMP） | いいえ | いいえ |
| 診断：その他の診断データ | 第三者の広告、デベロッパの広告、分析 | いいえ | いいえ |

アプリ自体（BonView のコード）が集めるデータはありません。
