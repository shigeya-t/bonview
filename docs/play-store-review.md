# Google Play 申請（Android）の準備

Android アプリを Google Play に公開するための、Play Console の入力内容と確認事項をまとめます。
iOS の申請は [app-store-review.md](app-store-review.md)、審査用のデモ映像やプライバシーの考え方は [testflight-review.md](testflight-review.md) と共通です。

## 1. 提出前のチェックリスト

### リポジトリ・ビルド

- [x] `targetSdk = 37`（Google Play の対象 API レベルの要件を満たす）、`minSdk = 28`。
- [x] ネイティブライブラリ（`libBonViewJNI.so`、FFmpeg、`libc++_shared.so`）はすべて LOAD セグメントが 16 KB（0x4000）境界。
  Google Play は Android 15 以降を対象にするアプリに 16 KB ページサイズ対応を求めています。確認のしかた：

  ```bash
  R=$(ls "$ANDROID_HOME"/ndk/30.*/toolchains/llvm/prebuilt/*/bin/llvm-readelf | head -1)
  mkdir -p build/aab && cd build/aab && unzip -oq ../../android/app/build/outputs/bundle/release/app-release.aab
  for f in base/lib/*/*.so; do echo "$f $("$R" -lW "$f" | awk '$1=="LOAD"{print $NF}' | sort -u | tr '\n' ' ')"; done
  ```

- [x] バックアップと機種変更の転送の対象外（`android:allowBackup="false"` + `data_extraction_rules.xml`）。プライバシーポリシーと一致。設定の書き出し（「設定を書き出す…」）は利用者が選んだ場所へのファイル保存で、データの収集・共有には当たらない（ポリシーに記載済み）。
- [x] リリース署名はアップロード鍵（`android/local.properties` の `signing.*`、コミットしない）。アプリの署名鍵は Play アプリ署名（Play App Signing）に任せる。
  **アップロード鍵（`.jks`）とパスワードは別の場所にもバックアップする**（なくした場合は Play Console からアップロード鍵のリセットを申請できますが、数日かかります）。
- [x] 本番の AdMob ID（`admob.appId` / `admob.bannerUnitId`）を `android/local.properties` に記入済み。デバッグビルドは常にテスト ID。
- [x] Android TV に申し込み済み（2026-12-31、設定 > 詳細設定 > フォーム ファクタ）。トラックはモバイル版と共通。手順は下の「Android TV の申し込み」。
- [ ] **Android TV の実機での確認**（申し込みの時点では、TV のエミュレーター（arm64）でリリースビルドのサーバー登録・接続・再生を見ただけ。32 ビットの TV も未確認）。
- [ ] バージョン：`versionName` / `versionCode` は `macOS/Resources/Info.plist` から取る（Apple 版と同じ番号）。
  Play では同じ `versionCode` を二度アップロードできないので、Play に出し直すときはビルド番号を上げる（AGENTS.md の Conventions）。
- [ ] `(cd android && ./gradlew bundleRelease)` → `android/app/build/outputs/bundle/release/app-release.aab` をアップロード。
  arm64-v8a、x86_64、armeabi-v7a（32 ビットの Android TV など）が入ります（Play が端末ごとに分けて配信するので、ABI が増えてもダウンロードサイズは増えません）。
- [ ] リリースビルドを実機で確認（接続・選局・字幕・番組表・PiP・バックグラウンド再生と通知・広告と同意画面・Android 17 の「付近のデバイス」の許可）。
  内部テスト版を Play から入れて確認するのが確実です（Play アプリ署名で署名し直されたもので動くことも確かめられる）。

### デベロッパー アカウント

- [x] （2026-12-31 に申請、承認済み）**2023 年 11 月 13 日以降に作った個人アカウント**の場合、製品版の公開の前に**クローズド テストを 12 人以上・14 日間連続**で行い、
  ダッシュボードの「製品版へのアクセスを申請」で質問に答える必要があります（審査は通常 7 日以内）。
  テスターは Google アカウント（メールアドレスのリスト or Google グループ）で登録し、オプトインしたまま 14 日間続けてもらう。途中で抜けると数え直しです。
  組織アカウント、または 2023 年 11 月 13 日より前に作った個人アカウントなら不要です。
- [ ] 本人確認、デベロッパーの連絡先メールアドレス（ストアに公開されます）と電話番号の確認。

### AdMob

- [x] AdMob にアプリ「BonView」（Android）と広告ユニット「Banner」を登録済み（ID は `android/local.properties`）。
- [ ] **app-ads.txt**：Android でも、Play のストア掲載情報の「ウェブサイト」のホスト名の直下を見に行きます。
  iOS と同じ `https://langria.net/bonview/` をウェブサイトにすれば、同じ AdMob アカウントの `https://langria.net/app-ads.txt` がそのまま使えます。
- [ ] 公開後、AdMob の「アプリの設定」でアプリを Google Play に紐付け、「アプリを確認」を行う（ストアに出てから検索できるようになります）。
- [ ] EEA・英国にも配信する場合は、AdMob の「プライバシーとメッセージ」で GDPR メッセージを公開する（日本のみの配信なら不要）。

## 2. アプリの作成（Play Console > すべてのアプリ > アプリを作成）

| 項目 | 入力内容 |
|---|---|
| アプリ名 | `BonView` |
| デフォルトの言語 | 日本語 – ja-JP |
| アプリ / ゲーム | アプリ |
| 無料 / 有料 | 無料（後から有料にはできません） |
| 申告 | デベロッパー プログラム ポリシー、米国の輸出法に同意 |

パッケージ名は最初の AAB で `io.github.shigeya_t.bonview` に決まり、以後変えられません。

## 3. ストアの設定 / メインのストア掲載情報（日本語）

| 項目 | 入力内容 |
|---|---|
| アプリ名（30 文字まで） | `BonView` |
| 簡単な説明（80 文字まで） | 下の「簡単な説明」 |
| 詳しい説明（4000 文字まで） | 下の「詳しい説明」 |
| アプリのカテゴリ | アプリ > **動画プレーヤー＆エディタ**（iOS はエンターテインメントですが、Play ではこちらが実際の機能に近い） |
| タグ | 「テレビ」「動画プレーヤー」など、候補から近いものを最大 5 つ |
| メールアドレス（公開） | 問い合わせを受けられるアドレス（必須） |
| ウェブサイト | `https://langria.net/bonview/`（上の app-ads.txt のため） |
| プライバシー ポリシー | `https://github.com/shigeya-t/bonview/blob/main/docs/privacy.md`（「アプリのコンテンツ」で入力） |

### 簡単な説明

```text
LAN上のBonDriverProxy(Ex)/BonDriverTunnelサーバーで地デジ・BS・CSを見るビューアー
```

### 詳しい説明

App Store の説明から、Android にない機能（AirPlay、iCloud）を外し、Android の機能に合わせたものです。
他のアプリの名前やキーワードの羅列は入れない（Play の「メタデータ」ポリシー）。

```text
BonView は、LAN 上の BonDriverProxy(Ex) / BonDriverTunnel サーバーに接続して、日本の地上デジタル・BS・CS 放送を Android のスマートフォン・タブレットと Android TV で見るためのアプリです。

ご利用には、チューナーをつないだ Windows / Linux の PC で動く BonDriverProxy(Ex) または BonDriverTunnel サーバーが必要です。アプリ単体ではテレビを受信できません。スクランブル解除はサーバー側で行います。

■ 主な機能
・サーバーの登録（BonDriver_Proxy.ini / .conf、BonDriver_Tunnel の ini の読み込みにも対応）
・チャンネルスキャン（地デジ・BS・CS）と、チャンネル一覧の並べ替え・表示の切り替え
・番組表（放送から取得、局ロゴ付き）、番組の検索とジャンルでの絞り込み
・字幕と文字スーパーの表示
・音声の切り替え、二重音声（主／副）
・インターレース解除（59.94p / 29.97p）
・横向きの全画面表示（スワイプでチャンネル切り替え）、タブレットの横画面ではサイドパネル表示
・ピクチャー・イン・ピクチャー、バックグラウンドでの音声再生、通知からの操作（スマートフォン・タブレット）
・Android TV では、リモコンで選局、番組表、番組情報、設定を操作
・設定の書き出しと読み込み（機種変更や、ほかの端末の BonView との受け渡しに）
・TS ファイルの再生

■ ご注意
・放送の受信とスクランブル解除は、利用者自身のサーバーで行います。BonView は映像を提供・配信するサービスではありません。
・端末とサーバーが同じネットワークにある必要があります。Android 17 以降では「付近のデバイス」の許可が必要です。
・画面下に広告（Google AdMob）を表示します。全画面表示、ピクチャー・イン・ピクチャー、Android TV では表示しません。

ソースコード（Mac 版・iPhone / iPad 版を含む）：https://github.com/shigeya-t/bonview
```

「設定の書き出しと読み込み」の行は 2027-01-01 に足したもので、Play Console にはまだ入れていません。次に掲載情報を変えるときに差し替えます。

### グラフィック

| 項目 | 要件 | 用意するもの |
|---|---|---|
| アプリアイコン | 512 × 512、32 ビット PNG（アルファ可）、1 MB まで | `sips -z 512 512 Resources/AppIcon.png --out build/playstore/icon-512.png`（`Resources/AppIcon.png` は 1024 px） |
| フィーチャー グラフィック（必須） | 1024 × 500、JPEG または 24 ビット PNG（アルファなし） | アイコン＋「BonView」＋短いキャッチ。実際の放送の映像・局ロゴは使わない |
| スマートフォンのスクリーンショット | 2〜8 枚、16:9 か 9:16、短辺 320 px 以上・長辺 3840 px まで | 下の 7. |
| 7 インチ / 10 インチ タブレットのスクリーンショット | 各 1〜8 枚（任意。タブレット向けの掲載・おすすめに必要） | 下の 7. |

| Android TV のスクリーンショット（TV に出すなら必須） | 1〜8 枚、16:9、8 MB まで | 下の 7. の `tv/` |
| テレビバナー | 1280 × 720、JPEG または PNG | `make_icon.swift` の `androidBanner(width: 1280)` で描いたもの |

アセット ライブラリへアップロードすると、開いている欄に全部（順番もばらばらで）入ります。要らないものは欄の × で外し、
ライブラリで選んで（複数可、選んだ順に入る）クリップのアイコンで足し直します。

### 掲載情報の保存と「AI アセットの申告」

- 「未公開として保存」だけでは掲載情報は完了扱いになりません（ダッシュボードの「ストアの掲載情報を設定する」が未完了のまま、
  リリースのプレビューで「詳しい説明を追加し、保存してください」のエラー）。「次へ」→ レビュー → **「保存」** まで進めます。
- レビューの手順で「AI アセットの申告」を聞かれます。ラベルを付けられるのは**画像だけ**（アイコン・フィーチャー グラフィック・
  スクリーンショット）で、説明文は対象外です。アイコンは既存のもの、フィーチャー グラフィックはスクリプトで描いたもの、
  スクリーンショットはアプリの実画面なので、**「アセットにラベルを付けない」**を選びました（画像生成 AI で作った画像を足すときは付け直す）。

## 4. アプリのコンテンツ（ポリシー > アプリのコンテンツ）

| 申告 | 回答 |
|---|---|
| プライバシー ポリシー | `https://github.com/shigeya-t/bonview/blob/main/docs/privacy.md`（Android 版の広告・通知・バックアップを記載済み） |
| 広告 | **はい、広告を表示します** |
| アプリのアクセス権 | **一部の機能が制限されている**（下の 4.1）。ログイン情報はなし |
| コンテンツのレーティング | 下の 4.2 |
| ターゲット ユーザー | 下の 4.3 |
| データ セーフティ | 下の 5. |
| 広告 ID | **はい**。用途：広告・マーケティング、分析、不正防止・セキュリティ（Google Mobile Ads SDK が `AD_ID` 権限を追加しています） |
| ニュースアプリ | いいえ |
| 政府機関のアプリ | いいえ |
| 金融関連の機能 | なし |
| 健康 | なし |
| フォアグラウンド サービスの権限 | 下の 4.4 |

### 4.1 アプリのアクセス権（審査担当者への説明、英語）

「一部またはすべての機能が制限されている」を選び、説明に次を入れます。ユーザー名・パスワードの欄は空のまま。
審査担当者はサーバーを持っていないので、iOS と同じく、設定の「TSファイルを再生…」でデモ映像（testflight-review.md の 3.、
GitHub のリリースに添付済み）を再生して確かめてもらいます。サーバーにつないだときの様子は、**画面収録（下の 4.4 と同じ動画でよい）の URL** で補います。

```text
BonView is a client for the user's own TV tuner server. It connects over the home LAN to a
BonDriverProxy(Ex) or BonDriverTunnel server (open-source software running on the user's Windows/Linux
PC with a Japanese ISDB-T/S tuner) and plays the MPEG-2 transport stream it sends. The app has no
accounts and no login. It provides no TV content, does not download content from the internet and does
no descrambling (that happens on the user's server). Without such a server on the same network, the app
can only show its settings and the server editor.

Because a reviewer will not have such a server, please test with the demo stream below, which plays
through exactly the same pipeline (demuxing, decoding, programme information, captions):

1. On the device, download the demo file in Chrome (it is saved to Downloads):
   https://github.com/shigeya-t/bonview/releases/download/v0.1.12/BonView-demo.ts
   (about 64 MB; a generated test pattern with a tone — no broadcast footage)
2. Open BonView and tap the gear icon at the top right (Settings). If a consent form or a "Nearby
   devices" permission request appears first, any answer works for this test.
3. In Settings, scroll to "ファイル" (File), tap "TSファイルを再生…" (Play TS file…) and pick
   BonView-demo.ts in Downloads.
4. The test pattern plays with a tone, captions at the bottom and a superimposed news line at the top.
   The "番組" (Programme) tab shows the current and next programme sent in the stream. The file is
   30 seconds long; the last picture stays at the end.
5. Turn the phone sideways for full screen. Going to the Home screen while it plays keeps the sound
   playing with a media notification and shows the video in picture-in-picture.

A screen recording of the app connected to a test server (a generated test pattern, no broadcast
footage), showing the channel list, the programme guide, background audio with the media notification,
and picture-in-picture:
<VIDEO URL>

How it is used with a server:
1. Settings (gear icon) > add a server: the server's LAN address and port (1192 for BonDriverProxy,
   1193 for BonDriverTunnel) and the BonDriver name, or import the server's .ini / .conf file.
2. On Android 17 and later the app asks for the "Nearby devices" (local network) permission, used only
   to connect to that address.
3. Settings > channel scan, then pick a channel in the list.

The UI is in Japanese only (the app is for Japanese digital TV).
Source code: https://github.com/shigeya-t/bonview
```

**実際の Play Console のフォーム（2026-12）**：「ログインの詳細」は「はい」を選んで項目を追加する形で、項目ごとに名前（60 文字まで）・
ユーザー名・パスワード・**その他の情報（500 文字まで）**の欄があり、上の長い文は入りません。名前を `Demo stream (no server needed)`、
ユーザー名とパスワードを空にして、その他の情報に次の短い版（483 文字）を入れました。保存するには、下の「この申告に含まれるログイン情報を
使用すると、このアプリ内のすべての機能とコンテンツ…を制限なくご利用いただけます」にチェックが必要です。AI による審査の切り替えは既定（オン）のまま。

```text
No account or login. The app connects to the user's own BonDriverProxy/BonDriverTunnel TV tuner server on their LAN, which reviewers won't have. To test without a server: 1) In Chrome, download https://github.com/shigeya-t/bonview/releases/download/v0.1.12/BonView-demo.ts 2) Open BonView > gear icon (Settings) > ファイル > TSファイルを再生… and pick the file. It plays a test pattern with sound and captions; Home starts PiP. Video of use with a server: <VIDEO URL>
```

**Android TV の審査**：多くの TV にはファイルを選ぶアプリがなく、上のデモ映像の手順は TV では試せません。TV 用の説明を項目として足そうとしましたが、
「すべての機能…を制限なくご利用いただけます」のチェックが必須で、TV については事実と違うので足していません。
審査で止まったら、サーバーが必要なことと画面収録の URL を返信で説明します。

### 4.2 コンテンツのレーティング（IARC の質問票）

| 項目 | 回答 |
|---|---|
| カテゴリ | **その他のすべてのアプリ**（ゲーム・SNS・参考書などではない） |
| 暴力・性的表現・言葉遣い・規制薬物・ギャンブル | すべて「いいえ」（アプリ自体のコンテンツについて答える。放送はアプリが提供するものではない） |
| ユーザー同士のやり取り、ユーザー生成コンテンツの共有 | いいえ |
| 位置情報の共有 | いいえ |
| デジタル商品の購入 | いいえ |
| 制限のないインターネット アクセス（アプリ内ブラウザ） | いいえ（放送局のホームページ・Web 検索は外部のブラウザで開くだけ） |

→ 日本では IARC の「3+」相当になる見込みです。「テレビ番組を表示するのに低すぎる」と指摘されたら、App Store と同じく成熟したテーマを「まれ」にして答え直します。

**実際の質問票（2026-12）**：カテゴリの画面で連絡先メールと「IARC の利用規約に同意します」のチェックが要ります。カテゴリ「その他のすべてのアプリの種類」の
質問は次の 9 問で（答えるごとに次の質問が出る）、すべて「いいえ」と答えました。

- アプリ パッケージに含まれるコンテンツに、レーティングに関連する内容（性・暴力・言葉など）があるか
- 音声通信・SMS・画像や音声の共有で他のユーザーと交流する機能があるか
- 最初のダウンロードに含まれないコンテンツ（Netflix の映画、Spotify の曲など）を呼び物にしたり宣伝したりしているか
  — BonView は番組を提供せず、利用者自身のサーバーやファイルを再生するだけなので「いいえ」。審査で指摘されたら「はい」にして答え直す
- 年齢制限のある商品や行為（タバコ・酒・銃・ギャンブル）の宣伝・販売が中心か
- 詳細な現在地を他のユーザーと共有するか
- デジタル商品を購入できるか
- 現金報酬・ギフトカード・暗号通貨・NFT などを出すか
- ウェブブラウザまたは検索エンジンか
- 主にニュースまたは教育のアプリか

結果はすべて最低の区分でした：IARC 3 歳以上、ESRB 全ユーザー対象、PEGI 3、USK すべての年齢層、ClassInd すべての年齢層。

### 4.3 ターゲット ユーザーとコンテンツ

- 対象年齢：**18 歳以上**（推奨）。13 歳未満を含めると「ファミリー」ポリシーの対象になり、広告 SDK とターゲット設定に追加の条件が付きます。
  16〜17 歳・13〜15 歳を含めてもファミリー ポリシーの対象にはなりませんが、AdMob で未成年向けの扱いの設定が要るので、特に理由がなければ 18 歳以上にします。
- 「子供の興味を引く可能性がある」：いいえ。

### 4.4 フォアグラウンド サービスの権限

`FOREGROUND_SERVICE_MEDIA_PLAYBACK`（`PlaybackService`、type `mediaPlayback`）を申告します。

| 項目 | 入力内容 |
|---|---|
| タスクの種類 | **メディアの再生** |
| 説明 | 下の文 |
| 動画のリンク | 再生中にホームへ戻り、通知に再生中のチャンネルが出て音声が続き、通知のボタンで停止・チャンネル切り替えができるところを撮った動画（YouTube の限定公開や Google ドライブの共有リンク。ログインなしで見られること） |

```text
While a TV channel is playing and the user leaves the app with background playback enabled (the default),
BonView keeps the TV audio playing from the user's own server. The foreground service of type
mediaPlayback runs only during that playback, shows a MediaStyle notification with the current channel
and programme (stop, previous / next channel), and stops when the user returns to the app, stops playback
or disables background playback in Settings. Without it the system would stop the audio as soon as the
user leaves the app.
```

`ACCESS_LOCAL_NETWORK`（Android 17 の「付近のデバイス」）は実行時の許可で、Play Console での申告が求められたら上の 4.1 の 2. と同じ説明を使います。

**実際のフォーム（2026-12）**：「アプリのコンテンツ」の一覧には出てこず、`…/app-content/foreground-services` を開いても、AAB の入った
リリースを（プレビューの画面で）**保存するまでは**権限の一覧が空です。保存後は `FOREGROUND_SERVICE_MEDIA_PLAYBACK` のタスクとして
「メディアの再生」「ピクチャー イン ピクチャーの表示」「その他」が並びます。「メディアの再生」だけにチェックし（PiP はアクティビティの機能で、
サービスは使わない）、求められるのは**動画のリンクだけ**でした（説明の欄は「その他」を選んだときだけ）。上の説明文は使っていません。
動画は YouTube の限定公開（ショート、28 秒）で、URL は Play Console の申告と 4.1 のログインの詳細に入れてあります（ここには書かない）。

## 5. データ セーフティ

Google Mobile Ads SDK 25.5.0 の公式の申告（<https://developers.google.com/admob/android/privacy/play-data-disclosure>、2026-12-11 更新）と
UMP SDK に合わせて答えます。SDK を上げたらこのページを読み直します。アプリ自体（BonView のコード）が端末の外へ送るデータは、
利用者が入力したサーバーへの接続だけで、開発者は何も受け取りません。

| 質問 | 回答 |
|---|---|
| 必要なユーザーデータの種類を収集または共有しますか | **はい**（広告 SDK） |
| 転送時に暗号化されますか | **はい**（SDK の通信は TLS） |
| アカウントの作成 | アカウントは作れない |
| データの削除をリクエストする方法 | **いいえ**（開発者はデータを持っていない。Google が持つデータは広告 ID のリセット・削除と Google のポリシーで扱われる） |
| 独立したセキュリティ審査 | いいえ |

データの種類（どれも「収集」と「共有」の両方にチェック。「一時的に処理」はいいえ、「必須」）：

| データの種類 | 目的（収集・共有とも） |
|---|---|
| 位置情報 > おおよその位置情報（IP アドレスから推定） | 広告またはマーケティング、分析、不正防止・セキュリティ・コンプライアンス |
| アプリのアクティビティ > アプリの操作（起動、広告のタップ・表示） | 広告またはマーケティング、分析、不正防止・セキュリティ・コンプライアンス |
| アプリの情報とパフォーマンス > クラッシュログ | 分析、不正防止・セキュリティ・コンプライアンス |
| アプリの情報とパフォーマンス > 診断情報（起動時間、ハング率、電力消費） | 広告またはマーケティング、分析、不正防止・セキュリティ・コンプライアンス |
| デバイスまたはその他の ID（広告 ID、アプリセット ID） | 広告またはマーケティング、分析、不正防止・セキュリティ・コンプライアンス |

「アプリの機能」と「パーソナライズ」は選ばない（アプリはこれらのデータを自分の機能には使わない。広告のパーソナライズは「広告またはマーケティング」に含まれる）。
回答の最後のプレビューが、プライバシーポリシーの「広告（Android 版）」と矛盾しないことを確認します。

## 6. リリース

1. **内部テスト**（テスト > 内部テスト）：AAB をアップロードし、自分の端末で Play から入れて動作確認。初回はここでパッケージ名・署名が決まります。
   Play アプリ署名の利用規約に同意し、「アプリの署名」ページでアップロード鍵の証明書が登録されたことを確認。
2. **クローズド テスト**（個人アカウントで必要な場合、上の 1.）：テスター 12 人以上、14 日間連続。テスター向けの説明にサーバーが必要なことを書く。
   フィードバックの内容と、それで直したことをメモしておく（製品版へのアクセスの申請で聞かれます）。
3. **製品版**：国 / 地域は**日本のみ**（日本の放送用で UI も日本語のみ）。段階的公開は任意（最初は 100% で問題ない）。
4. 公開の管理：「公開の概要」で「変更内容を審査に送信」。初回の審査は数日〜1 週間程度。

### 製品版へのアクセスの申請で聞かれること（2026-12）

ダッシュボードの「本番環境へのアクセスを申請」から。3 ページで、文章の欄は各 300 文字まで。最後の「適用」が送信ボタンです。

1. クローズド テストについて：テスターの募集方法、募集のしやすさ（5 段階）、テスターが行った操作（全機能を使ったか、実際の使い方との違い）、フィードバックの概要と集め方
2. アプリに関する情報：対象ユーザー、アプリの価値、初年度のインストール数の想定
3. 製品版の準備状況：テストを受けて加えた変更、準備ができたと判断した方法

### リリースの作成で気をつけること

- クローズド テストのトラック（「クローズド テスト - Alpha」）にも**国 / 地域**の設定が要ります。未設定だとリリースのプレビューで
  「このトラックの国または地域が選択されていません」のエラー。トラックの「国 / 地域」タブで**日本だけ**を追加します。
- リリースノートの欄には `<ja-JP>` とプレースホルダの文が最初から入っています。その後ろに書き足すと「`</ja-JP>` が必要です」の
  エラーになるので、全部選んで消してから下の文を貼ります。
- プレビューには警告が 2 件残りますが、審査には送れます：テスター未設定（テスターに配信されない）と、ネイティブ コードの
  デバッグ シンボル未アップロード（任意）。
- AAB は約 24 MB です。ブラウザ操作（Claude in Chrome）のファイル アップロードは 10 MB までなので、その場合は手で上げるか、
  `127.0.0.1` で一時的に配信した AAB をページの中で取ってきてファイル欄に入れます（終わったら配信を止める）。
  配信側は `Access-Control-Allow-Origin: https://play.google.com` と `Access-Control-Allow-Private-Network: true` を返し
  （`OPTIONS` にも）、ページでは `fetch` した Blob を `File` にして `DataTransfer` で `accept=".aab"` の
  `input[type=file]` に入れ、`change` イベントを送ります。
- リリースを保存すると「公開の概要」に送信待ちの変更として並び、送信するとまず「一般的な問題のクイック チェック」（約 15 分）が走り、
  終わると自動で審査に回ります。

### Android TV の申し込み

1. ストアの掲載情報に Android TV のスクリーンショット（とバナー）を入れて保存する。これが済むまで次の手順は選べない。
2. 設定 > 詳細設定 > フォーム ファクタ >「フォーム ファクタを追加」> Android TV >「オプトインし、審査ポリシーに同意」。
3. `LEANBACK_LAUNCHER` の入った AAB のリリースと一緒に、「公開の概要」から審査に送る（Android TV の品質ガイドラインで審査される）。

### 申請の記録

| 日付 | 内容 |
|---|---|
| 2026-12-16 | クローズド テスト（Alpha）に 0.1.20 (28) を作成し、国は日本のみ。ストアの掲載情報・ストアの設定・アプリのコンテンツと一緒に 12 件の変更を審査に送信。テスターは未設定のまま（あとで追加する） |
| 2026-12-17 | 0.1.20 (28) が Alpha のテスターに公開された |
| 2026-12-20 | Alpha に 0.1.21 (29) を作成（`main` の b92ac61 からビルド）して審査に送信。プレビューの警告はデバッグ シンボル未アップロードの 1 件だけ、対応端末数は前回と同じ |
| 2026-12-24 | Alpha に 0.1.22 (30) を作成（`main` の 2bfe490 からビルド）して審査に送信。0.1.21 (29) は 12-20 に公開済み。プレビューの警告はデバッグ シンボル未アップロードの 1 件だけ、対応端末数は前回と同じ |
| 2026-12-31 | Alpha に 0.1.23 (31) を作成（`main` の 6b81887 ＋ バージョン変更からビルド）し、Android TV の申し込み、TV のスクリーンショットとバナー、説明文の変更と合わせて 5 件を審査に送信。0.1.22 (30) は 12-24 に公開済み。対応端末は電話 9,860（＋2,085）、タブレット 6,172（＋1,286）、テレビ 2,446（新規）、外れた端末は 0。警告はデバッグ シンボル未アップロードの 1 件だけ。12 人・14 日間の条件も達成 |
| 2026-12-31 | 製品版へのアクセスを申請（11:51、審査は通常 7 日ほど、結果はアカウント所有者にメールで届く）。2027-01-01 に見たときには承認されていた。0.1.23 (31) も 12-31 12:13 に Alpha で公開済み |
| 2027-01-01 | **製品版**に 0.1.24 (32) を作成（`main` の c3a6329 ＋ バージョン変更からビルド、完全公開）し、国 / 地域に日本だけを追加して、2 件の変更を審査に送信。管理対象の公開はオフなので、承認されるとそのまま一般公開される。警告はデバッグ シンボル未アップロードの 1 件だけ |

### リリースノート（初回）

```text
<ja-JP>
はじめてのリリースです。
LAN 上の BonDriverProxy(Ex) / BonDriverTunnel サーバーに接続して、地デジ・BS・CS を視聴できます。番組表、字幕・文字スーパー、ピクチャー・イン・ピクチャー、バックグラウンド再生に対応しています。
</ja-JP>
```

2 回目以降は GitHub リリースノートの Android の項目を短くまとめます。

### リリースノート（0.1.21 (29)）

```text
<ja-JP>
設定の書き出しと読み込みに対応しました。設定の「設定を書き出す…」で、サーバー、チャンネルリスト、表示の設定を 1 つのファイルに保存でき、「設定ファイルから読み込む…」で元に戻せます。機種変更や再インストールのときにお使いください。
チャンネルタブに戻ったとき、視聴中のチャンネルが見えるようにしました。
</ja-JP>
```

### リリースノート（0.1.22 (30)）

```text
<ja-JP>
字幕の不具合を直しました。
・一部の字幕が表示されないことがあるのを直しました。
・字幕の背景が赤く表示されることがあるのを直し、放送の指定どおりの色にしました。
・局ロゴの一部の色が正しくないのを直しました。
</ja-JP>
```

### リリースノート（0.1.23 (31)）

```text
<ja-JP>
Android TV に対応しました。リモコンで選局、番組表、番組情報、設定を操作できます。
・32 ビットの端末でも動くようにしました。
・インターレースの解除を GPU で行い、再生中の負荷を減らしました。
・字幕のない番組で「字幕」と表示されることがあるのを直しました。
・アプリアイコンを見やすくしました。
</ja-JP>
```

### リリースノート（0.1.24 (32)、製品版の初回）

```text
<ja-JP>
はじめての一般公開です。
LAN 上の BonDriverProxy(Ex) / BonDriverTunnel サーバーに接続して、地デジ・BS・CS をスマートフォン、タブレット、Android TV で視聴できます。番組表、字幕・文字スーパー、ピクチャー・イン・ピクチャー、バックグラウンド再生（スマートフォン・タブレット）に対応しています。
テスト版からは、サーバーを切り替えたあとに選局されないことがあるのを直しました。
</ja-JP>
```

### バージョン名について

Play に表示されるバージョンは `versionName`（ビルドのバージョン、例 `0.1.20`）です。App Store のバージョン名（`1.1` など）とは別の番号になります。
揃えたい場合は `android/app/build.gradle.kts` で `versionName` だけ別に指定します（`versionCode` は Info.plist のビルド番号のまま）。

## 7. スクリーンショット

撮ったものは `build/playstore/`（コミットしない）：

| ファイル | 内容 |
|---|---|
| `phone/01-player.png` | 縦向きの視聴画面（字幕・文字スーパー）＋チャンネル一覧 |
| `phone/02-guide.png` | 番組表 |
| `phone/03-program.png` | 縦向きの視聴画面＋番組タブ |
| `phone/04-fullscreen.png` | 横向きの全画面（1920 × 1080） |
| `tv/tv-01-player.png` 〜 `tv-04-menu.png`、`tv/tv-banner-1280x720.png` | Android TV（1920 × 1080）：視聴画面・チャンネル一覧・番組表・メニュー、バナー。`android-tv` のエミュレーターは時計を変えられないので、デモ映像の `--start` を撮る時刻に合わせる |
| `tablet10/…`、`tablet7/…` | タブレット（任意。初回の申請では用意していない） |

縦向きは 1080 × 1920 で撮りました（エミュレーターの画面を `adb shell wm size 1080x1920` にして、終わったら `wm size reset`）。
初回の申請では掲載順を 04（全画面）→ 02 → 03 → 01 にしています。
フィーチャー グラフィックとアイコンも `build/playstore/` に置きました。

### 撮り方

1. デモ映像を作り、モックサーバーで流す：app-store-review.md の 7. の 1. と同じコマンド（`build/appstore/ts/` を使い回してよい）。
2. エミュレーター（Pixel 系の電話と Pixel Tablet。`-gpu host` で起動）にデバッグビルドを入れ、**`--ez BonViewScreenshots true` を付けて起動**する。
   同意画面とテスト広告を出さない設定で、端末に保存されます（`false` で戻す）：

   ```bash
   (cd android && ./gradlew installDebug -Pabis=arm64-v8a)
   adb shell am start -n io.github.shigeya_t.bonview/.MainActivity --ez BonViewScreenshots true
   adb shell settings put global sysui_demo_allowed 1
   adb shell am broadcast -a com.android.systemui.demo -e command clock -e hhmm 1920
   adb shell am broadcast -a com.android.systemui.demo -e command battery -e level 100 -e plugged false
   ```

   Intel の Mac のエミュレーターは x86_64（`-Pabis=x86_64`）。

3. 設定でサーバー（**10.0.2.2**、ポート 11920 — エミュレーターからホストへのアドレス）を登録 → チャンネルスキャン → 番組表を取得。
4. `adb exec-out screencap -p > out.png` で撮る。デモ映像は 30 秒で一巡し、文字スーパーは 4〜9 秒目だけ出るので、1 秒おきに何枚か撮って選ぶ。
   全画面のコントロールは字幕に重なるので、自動で消えてから撮る。
5. 終わったらデモモードを戻す：`adb shell am broadcast -a com.android.systemui.demo -e command exit`。

### 注意

- 映すのは `scripts/make_demo_ts.py` で生成したデモ映像だけ（実際の放送の映像・番組名・局ロゴは使わない）。
- 4.1 / 4.4 の画面収録も同じ環境で `adb shell screenrecord /sdcard/bonview.mp4`（最長 3 分）で撮れます。通知とピクチャー・イン・ピクチャーを映すこと。

## 8. 審査で止まりやすい点

- **機能の不具合・最小限の機能**：審査担当者はサーバーを持っていません。iOS と同じく、4.1 の手順でデモ映像を「TSファイルを再生…」で再生してもらいます。
  「アプリが動かない」と言われたら、デモ映像の手順と動画の URL、サーバーが必要なことが説明の冒頭に書いてあることを示して再審査を依頼します。
- **知的財産権**：アプリはコンテンツを提供・配信せず、利用者自身が受信した放送を自分の端末で見るクライアントであることを、説明と 4.1 で明記しています。
  スクリーンショット・フィーチャー グラフィック・動画に実際の放送を映さないこと。
- **メタデータ**：説明に他社のアプリ名やキーワードの羅列を入れない。「無料」「No.1」などの宣伝文句も入れない。
- **広告**：バナーはコンテンツやボタンに重ならず、全画面と PiP では出しません。誤タップを誘う配置にしない（UI を変えるときも）。
- **フォアグラウンド サービス**：4.4 の動画が、実際に通知が出て音声が続くところを映していること。
- **データ セーフティ**：SDK の申告と食い違うと、公開後に修正を求められます。SDK を上げたら 5. を見直します。
- **ライセンス**：FFmpeg（LGPL 2.1）は共有ライブラリとして同梱し、設定 > ライセンスに本文とソースの入手先を表示しています。同じ版の FFmpeg のソースは GitHub のリリースにも添付しています（`package_release.sh`）。
