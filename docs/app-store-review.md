# App Store 申請（iOS / iPadOS）の準備

TestFlight の外部テスト（[testflight-review.md](testflight-review.md)）の次の段階として、App Store に公開するための
入力内容と確認事項をまとめます。審査メモ・デモ映像・「App のプライバシー」は TestFlight と共通なので、そちらを参照します。
Android 版の Google Play への申請は [play-store-review.md](play-store-review.md) にまとめています。

## 1. 提出前のチェックリスト

### リポジトリ・ビルド

- [x] プライバシーマニフェスト、`ITSAppUsesNonExemptEncryption = NO`、利用目的の文言（ローカルネットワーク・トラッキング）。
- [x] iPad はマルチタスク対応（`UIRequiresFullScreen = NO`、iPad は 4 方向すべて）。
- [x] サポートページ [support.md](support.md)、プライバシーポリシー [privacy.md](privacy.md)。
- [ ] 本番の AdMob ID が入っていること（アーカイブした `Info.plist` の `GADApplicationIdentifier` がテスト ID `ca-app-pub-3940256099942544~…` でない）。
- [ ] `iOS/project.yml` と `macOS/Resources/Info.plist` のバージョン・ビルド番号を上げてアップロード（手順は testflight-review.md の 1.）。
- [ ] 申請するビルドを TestFlight で実機確認（接続・選局・字幕・番組表・PiP・バックグラウンド再生・広告の表示と ATT）。

### AdMob

- [ ] EEA・英国にも配信する場合は、AdMob の「プライバシーとメッセージ」で GDPR メッセージを公開する（日本のみの配信なら不要）。
- [x] **app-ads.txt**：AdMob は App Store の「マーケティング URL」（ストアの「デベロッパの Web サイト」）のホスト名の直下 `https://<ホスト名>/app-ads.txt` を見に行きます。
  中身は AdMob の「アプリ > app-ads.txt > 設定方法」に表示される 1 行（`google.com, pub-…, DIRECT, f08c47fec0942fa0`）。
  確認が通るまで、新しいアプリは広告が十分に配信されません（AdMob のアプリの承認）。
  - 1.0.1・1.0.2 では GitHub Pages のユーザーサイト（`https://shigeya-t.github.io/`、リポジトリ `shigeya-t.github.io`）に置きましたが、
    AdMob は「app-ads.txt イニシアチブでサポートされていないドメイン」として受け付けませんでした（`*.github.io` は自分のドメインと扱われない）。
  - 1.0.3 から、マーケティング URL を `https://langria.net/bonview/` にしました（Langria のリポジトリ `docs/bonview/`、shigeya-t/Langria#118）。
    同じ AdMob アカウントなので、Langria の `https://langria.net/app-ads.txt` がそのまま使えます。Langria 側でこのページや app-ads.txt を消さないこと。
- [x] 1.0.3 の申請で、マーケティング URL を `https://langria.net/bonview/` にした（公開済みのバージョンでは変えられません。下の「1.0.3 の申請」）。
- [ ] 公開後、AdMob の「アプリの設定」でアプリを App Store に紐付ける（ストアに出てから検索できるようになります）。

### App Store Connect

下の 2.〜6. を入力し、スクリーンショット（7.）をアップロードして「審査用に追加」→「審査へ提出」。

## 2. App 情報（App Information）

| 項目 | 入力内容 |
|---|---|
| 名前 | `BonView` |
| サブタイトル（30 文字まで） | `BonDriverサーバーでテレビを見る` |
| プライマリ言語 | 日本語 |
| カテゴリ | プライマリ：エンターテインメント、セカンダリ：写真/ビデオ（`LSApplicationCategoryType` も entertainment） |
| コンテンツ配信権 | 下の 4. |
| 年齢制限 | 下の 5. |
| プライバシーポリシー URL | `https://github.com/shigeya-t/bonview/blob/main/docs/privacy.md` |
| App のプライバシー | testflight-review.md の 7.（広告のデータ）。アプリ自体が集めるデータはなし |

## 3. バージョン情報（日本語）

| 項目 | 入力内容 |
|---|---|
| プロモーション用テキスト（170 文字まで、審査なしで変更可） | 下の「プロモーション用テキスト」 |
| 説明（4000 文字まで） | 下の「説明」 |
| キーワード（100 文字まで、カンマ区切り） | `テレビ,地デジ,BS,CS,番組表,字幕,BonDriverProxy,BonDriverTunnel,TS,ISDB,PiP,ライブ`（他のアプリの名前は入れない：ガイドライン 2.3.7 でリジェクトされるおそれがある） |
| サポート URL | `https://github.com/shigeya-t/bonview/blob/main/docs/support.md` |
| マーケティング URL | `https://langria.net/bonview/`（1.0.3 から。1.0.1・1.0.2 は `https://shigeya-t.github.io/`。上の AdMob 参照） |
| 著作権 | `2026 <氏名または屋号>`（ストアに表示されます） |
| バージョンのリリース | 1.0.2 から「自動でリリース」（承認されるとそのまま公開。1.0・1.0.1 は「手動でリリース」でした）。新しいバージョンを作ると選択が変わることがあるので、提出前に確認する |
| 価格と配信状況 | 無料。配信国・地域は**日本のみ**（日本の放送用で UI も日本語のみ。EU に出さなければ DSA のトレーダー情報も不要） |

### プロモーション用テキスト

> LAN 上の BonDriverProxy(Ex) / BonDriverTunnel サーバーにつないで、地デジ・BS・CS を iPhone / iPad で。番組表、字幕、ピクチャ・イン・ピクチャ、バックグラウンド再生に対応。

### 説明

```text
BonView は、LAN 上の BonDriverProxy(Ex) / BonDriverTunnel サーバーに接続して、日本の地上デジタル・BS・CS 放送を iPhone / iPad で見るためのアプリです。

ご利用には、チューナーをつないだ Windows / Linux の PC で動く BonDriverProxy(Ex) または BonDriverTunnel サーバーが必要です。アプリ単体ではテレビを受信できません。スクランブル解除はサーバー側で行います。

■ 主な機能
・サーバーの登録（BonDriver_Proxy.ini / .conf、BonDriver_Tunnel の ini の読み込みにも対応）
・チャンネルスキャン（地デジ・BS・CS）と、チャンネル一覧の並べ替え・表示の切り替え
・番組表（放送から取得、局ロゴ付き）と番組情報
・字幕と文字スーパーの表示
・音声の切り替え、二重音声（主／副）
・インターレース解除（59.94p / 29.97p）、H.264 / HEVC のハードウェアデコード
・ピクチャ・イン・ピクチャ、バックグラウンドでの音声再生、コントロールセンターからの操作
・AirPlay
・iCloud で設定・番組表・局ロゴを端末間で共有（Mac 版 BonView とも共有できます）
・TS ファイルの再生（ファイル App から）

■ ご注意
・放送の受信とスクランブル解除は、利用者自身のサーバーで行います。BonView は映像を提供・配信するサービスではありません。
・iPhone / iPad とサーバーが同じネットワークにある必要があります。
・画面下に広告（Google AdMob）を表示します。全画面表示では表示しません。

ソースコード（Mac 版を含む）：https://github.com/shigeya-t/bonview
```

### このバージョンの新機能（2 回目以降の提出で入力）

初回は不要です。以降は GitHub リリースノートの iOS の項目を短くまとめます。

#### 1.0.1 の申請（2026-12-10 に審査へ提出、ビルド 0.1.15 (23)）

App Store のバージョン名はビルドのバージョンとは別です。最初の公開は「1.0」（ビルド 0.1.14 (22)）、今回は「1.0.1」（ビルド 0.1.15 (23)）。
App Store のバージョン名は前回より大きければよく、ビルドの `MARKETING_VERSION` と一致しなくても提出できます。

iOS 版のアプリの中身は 0.1.14 (22) と同じです（0.1.15 の変更は Mac 版の自動アップデートだけ）。
このバージョンの目的は、公開済みのバージョンでは変えられないマーケティング URL を app-ads.txt のサイトにすることです。

App Store Connect での手順：

1. 「配信」タブの「iOS App」の横の「+」でバージョン `1.0.1` を追加。
2. 「ビルド」にビルド 0.1.15 (23) を選ぶ（TestFlight で処理が終わり、ITMS の警告がないことを確認してから）。
3. **マーケティング URL** を `https://shigeya-t.github.io/` に変更。
4. 「このバージョンの新機能」に下の文を入力。説明・キーワード・スクリーンショット・年齢制限・App のプライバシーは 1.0 から引き継がれるので変更不要。リリースは前回と同じ「手動でリリース」。
5. 「審査用に追加」→「審査へ提出」。追加の質問が出たら 1.0 と同じ回答（輸出コンプライアンスは `ITSAppUsesNonExemptEncryption = NO` で回答済み）。
6. 公開後、AdMob の「アプリ > app-ads.txt」で「アップデートを確認」を押し、「検証済み」になることを確認する（最大 24 時間）。

このバージョンの新機能：

```text
・アプリの動作に変更はありません。
・App Store に「デベロッパの Web サイト」を追加しました。
```

#### 1.0.2 の申請（2026-12-11 に審査へ提出、ビルド 0.1.16 (24)）

変更は iOS 版の広告バナーをインライン アダプティブにして小さくしたこと（#67）だけです。手順は 1.0.1 と同じで、違いは次のとおり。

- 新しいバージョンには前のバージョンの「このバージョンの新機能」が入っているので、書き足さずに置き換える。
- マーケティング URL は 1.0.1 から引き継がれる（`https://shigeya-t.github.io/`）。
- リリースは「自動でリリース」にした。

このバージョンの新機能：

```text
・画面下の広告バナーを小さくしました。
```

#### 1.0.3 の申請（2026-12-12 に審査へ提出、ビルド 0.1.17 (25)）

アプリの中身は 0.1.16 (24) と同じで、バージョンを上げただけです。目的は、マーケティング URL を `https://langria.net/bonview/` にして
AdMob の app-ads.txt の確認を通すこと（上の AdMob 参照）。手順は 1.0.2 と同じで、マーケティング URL だけ変えます。リリースは「自動でリリース」。

公開後、AdMob の「アプリ > app-ads.txt」で BonView の行の「アップデートを確認」を押し、`https://langria.net/app-ads.txt` で「検証済み」になることを確認する
（最大 24 時間）。続けて「アプリの設定」の「アプリを確認」も行う。

このバージョンの新機能：

```text
・デベロッパの Web サイトを新しいアドレスに変更しました。
```

#### 1.1 の申請（2026-12-16 に審査へ提出、ビルド 0.1.20 (28)）

1.0.3 以降の iOS 版の変更（番組検索とジャンルでの絞り込み、「音声・字幕」タブのサービスの長押しメニュー、番組表の効率化と修正）を出します。
新しい機能が入るので、App Store のバージョン名は 1.0.4 ではなく `1.1` にしました。手順は 1.0.2 と同じです。

- マーケティング URL（`https://langria.net/bonview/`）は 1.0.3 から引き継がれる。
- リリースは「自動でリリース」で、新しいバージョンでも選ばれたままだった。

このバージョンの新機能：

```text
・番組表で番組を検索できるようになりました。すべてのチャンネルから、これから放送する番組を探せます。
・番組表のジャンルのメニューで、選んだジャンルの番組を目立たせたり、検索結果を絞り込んだりできるようになりました。
・「音声・字幕」タブのサービスを長押しすると、放送局のホームページや Web 検索を開けるようになりました。
・番組表の表示を速くするなど、細かな改善と修正を行いました。
```

#### 1.1.1 の申請（2026-12-25 に審査へ提出、ビルド 0.1.22 (30)）

1.1 以降の iOS 版の変更は、字幕と局ロゴの不具合の修正（#128・#129）だけなので、App Store のバージョン名は `1.1.1` にしました。
ビルドは 12/24 に TestFlight へアップロードしたものです。手順は 1.0.2 と同じで、マーケティング URL と「自動でリリース」は 1.1 から引き継がれていました。

このバージョンの新機能：

```text
・一部の字幕が表示されないことがあるのを修正しました。
・字幕の背景が赤く表示されることがあるのを修正しました。
・局ロゴの一部の色が正しくないのを修正しました。
```

## 4. コンテンツ配信権（Content Rights）

「App にサードパーティのコンテンツが含まれる、または表示・アクセスしますか？」

- 推奨：**はい**。アプリはテレビ放送（放送局の著作物）を表示します。続く「必要な権利を持っているか、または各国・地域の法律で使用が認められているか」は、
  利用者が自分で受信した放送を自分の端末で見るためのクライアント（コンテンツの提供・配信はしない、私的使用）として**はい**と答える想定です。
  最終的な判断は提出者が行ってください。
- 審査メモにも同じ趣旨（アプリはコンテンツを提供しない、ダウンロードしない、スクランブル解除しない）を書いています（testflight-review.md の 5.）。

## 5. 年齢制限（Age Rating）

2025 年からの新しい質問票（iOS 26 以降は 4+ / 9+ / 13+ / 16+ / 18+）。アプリ自体の機能について答えます。

| 区分 | 回答 |
|---|---|
| App 内のコントロール（ペアレンタルコントロール、年齢確認） | なし |
| 機能：制限のない Web アクセス | **いいえ**（放送局のページや Web 検索は外部の Safari で開くだけで、アプリ内ブラウザはありません） |
| 機能：ユーザー生成コンテンツ、ソーシャルメディア、メッセージとチャット、位置情報の共有 | いいえ |
| 機能：広告 | **はい**（AdMob のバナー） |
| 成熟したテーマ、医療・健康、性的表現・ヌード、暴力、偶然性に基づくアクティビティ | すべて「なし」 |

→ **4+** になります（広告は 4+ に含まれます）。
放送の内容はアプリが提供するものではありませんが、審査で「テレビ番組を表示するので年齢を上げるべき」と指摘された場合は、成熟したテーマ等を「まれ／軽度」に変えて 13+ 程度にします。

## 6. App Review に関する情報

| 項目 | 入力内容 |
|---|---|
| サインインが必要 | **オフ** |
| 連絡先 | 氏名・電話番号・メール（公開されません） |
| メモ | testflight-review.md の 5.「Review Notes」をそのまま貼る（デモ映像の URL を含む） |
| 添付ファイル | 任意。サーバーに接続して選局・番組表・字幕・PiP を操作する画面収録（数十秒）を付けると、2.1（審査できない）で止まりにくくなります。実際の放送は映さず、下の 7. と同じ `mock_bdp_server.py` + デモ映像で収録します |

## 7. スクリーンショット

必須サイズ（足りないサイズは App Store Connect が縮小して使います）：

| 端末 | サイズ（縦） | 撮るシミュレーター |
|---|---|---|
| iPhone（Dynamic Island、中） | 1206 × 2622（または 1179 × 2556） | iPhone 17 Pro など |
| iPad 13 インチ | 2064 × 2752（または 2048 × 2732） | iPad Pro 13-inch (M5) など |
| iPhone Duo（任意。iOS 27.1 SDK 以降のビルドは **2027 年 4 月から必須**） | 内側 2007 × 2853 / 外側 1398 × 2034 | iPhone Duo |

撮ったものは `build/appstore/`（コミットしない）：

| ファイル | 内容 |
|---|---|
| `iphone/01-program.png` | 視聴画面（字幕・文字スーパー）＋番組タブ（1206 × 2622） |
| `iphone/02-channels.png` | チャンネル一覧（スキャン後、3 桁番号と放送中の番組） |
| `iphone/03-guide.png` | 番組表 |
| `iphone/04-fullscreen.png` | 横向きの全画面（2622 × 1206） |
| `ipad/01-program.png` 〜 `03-guide.png` | iPad 横向き（映像＋サイドパネル、2752 × 2064）：番組・チャンネル一覧・番組表 |
| `duo/outer-01-program.png`、`outer-02-channels.png` | iPhone Duo を閉じた状態（外側画面、1398 × 2034）：視聴画面＋番組タブ、チャンネル一覧 |
| `duo/inner-01-program.png` 〜 `inner-03-guide.png` | iPhone Duo を開いた状態（内側画面は横向きで 2853 × 2007、映像＋サイドパネル）：番組タブ・チャンネル一覧・番組表 |

### 撮り方

1. デモ映像（架空の局名・番組名）を作り、モックサーバーで流す（シミュレーターからは 127.0.0.1 で接続できる）：

   ```bash
   mkdir -p build/appstore/ts && cd build/appstore/ts
   ../../../scripts/make_demo_ts.py 1.ts --sid 1024 --key 1 --name "デモテレビ" --title "イブニングニュース" --text "BonView の動作確認用に生成したテスト映像です。字幕と文字スーパーを表示します。" --next "天気と交通" --start 2026-12-09T19:00 --seconds 30 --captions --schedule-days 2
   ../../../scripts/make_demo_ts.py 2.ts --sid 1032 --key 2 --name "サンプル放送" --title "シネマタイム" --next "ドキュメント特集" --start 2026-12-09T19:00 --minutes 120 --pattern smptehdbars --tone 523 --schedule-days 2
   ../../../scripts/make_demo_ts.py 3.ts --sid 1040 --key 4 --name "テスト総合" --title "クッキング教室" --next "クイズの時間" --start 2026-12-09T19:00 --minutes 30 --pattern mandelbrot --tone 659 --schedule-days 2
   ../../../scripts/make_demo_ts.py 4.ts --sid 1048 --key 6 --name "BonView ch" --title "音楽ライブ" --next "スポーツニュース" --start 2026-12-09T18:30 --minutes 90 --pattern testsrc --tone 784 --schedule-days 2
   cd ../../.. && scripts/mock_bdp_server.py --port 11920 --tunnel-port 0 --space-name "地デジ" build/appstore/ts/{1,2,3,4}.ts
   ```

2. `scripts/build_ios.sh`（Debug）でビルドしてシミュレーターに入れ、**`-BonViewScreenshots YES` を付けて起動**する。Debug ビルドだけの起動引数で、
   Google の同意画面・ATT の確認・テスト広告を出さない（シミュレーターでは本番 ID でも「Test Ad」が出るため）：

   ```bash
   xcrun simctl install booted build/ios/Build/Products/Debug-iphonesimulator/BonView.app
   xcrun simctl status_bar booted override --time 19:20 --batteryState charged --batteryLevel 100 --wifiBars 3 --cellularBars 4
   xcrun simctl launch booted io.github.shigeya-t.BonView -BonViewScreenshots YES
   ```

3. 設定でサーバー（127.0.0.1、ポート 11920）を登録 → チャンネルスキャン → 番組表を取得。
   シミュレーターが iCloud にサインインしていると、iCloud の設定同期が古いサーバー一覧で上書きすることがあるので、そのときは「iCloud で設定を同期」をオフにする。
   2 台目以降は 1 台目のアプリのコンテナから `Library/Preferences/io.github.shigeya-t.BonView.plist`（`profiles`・`scan.`・`currentProfile` など）を
   `xcrun simctl spawn <udid> defaults import <コンテナ>/Library/Preferences/io.github.shigeya-t.BonView <plist>` で、`Library/Application Support/BonView/EPG/` をそのままコピーすると早い。
4. `xcrun simctl io <udid> screenshot out.png` で撮る（iPhone Duo は画面が 2 つあるので `--display=1`（外側）/ `--display=3`（内側）を付ける。
   番号は `xcrun simctl io <udid> enumerate` で確認。開閉はシミュレーターの姿勢の設定で切り替える）。デモ映像は 30 秒で一巡し、文字スーパーは 4〜9 秒目だけ出るので、1 秒おきに何枚か撮って選ぶ。
   全画面の操作バーは字幕に重なるので、自動で消えてから撮る。
5. PNG のアルファチャンネルを外す：`ffmpeg -i in.png -pix_fmt rgb24 out.png`。

### 注意

- 映すのは `scripts/make_demo_ts.py` で生成したデモ映像だけ（実際の放送の映像・番組名・局ロゴは使わない）。
- 広告欄は映していません（上の起動引数）。審査で「スクリーンショットが実際のアプリと違う」と言われることは通常ありませんが、言われたら Release ビルドの実機で撮り直します。
- アルファチャンネルは不可。各サイズ 1〜10 枚。縦と横は混ぜてかまいません。

## 8. 審査で止まりやすい点（App Store 審査で追加で見られるもの）

TestFlight の 6. に加えて：

- **1.5 / サポート URL**：連絡手段が分かるページであること。support.md は GitHub Issues を案内しています。GitHub アカウントが無い人も連絡できるよう、
  メールアドレスやフォームを足すよう求められたら、support.md に追記します。
- **2.3（正確なメタデータ）**：説明の冒頭にサーバーが必要なことを書いています。スクリーンショットには実際の放送を映さないこと。
- **5.2.3（オーディオ／ビデオのダウンロード、第三者のコンテンツ）**：録画・保存機能は無く、TS の再生は利用者が持っているファイルだけです。
- **3.1（課金）**：アプリ内課金なし。広告の非表示を有料にする場合は App 内課金が必要になります。
- **5.1.2（ATT）**：トラッキング許可を断っても全機能が使えること（審査メモに記載済み）。
