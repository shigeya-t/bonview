<p align="center">
  <img src="Resources/AppIcon.png" width="128" alt="BonView icon">
</p>

<h1 align="center">BonView</h1>

<p align="center">
  Windows / Linux の BonDriver サーバーにネットワーク越しに接続して、<br>
  日本のデジタル放送（ISDB-T / ISDB-S）を macOS で視聴するネイティブアプリ
</p>

---

Mac に直接つなげられるテレビチューナーはほとんどありません。BonView は、チューナーを挿した Windows / Linux マシンで動いている **BonDriverProxy(Ex)** または **BonDriverTunnel** に LAN 経由で接続し、届いた MPEG-2 TS を Mac 上でデコードして表示します。

Mac 側にドライバーやカードリーダーは要りません。

<p align="center">
  <img src="docs/images/screenshot-channels.png" width="800" alt="BonView: チャンネル一覧（チャンネルスキャン後）">
</p>
<p align="center">
  <img src="docs/images/screenshot-program.png" width="800" alt="BonView: 番組情報パネル">
</p>
<p align="center"><sub>※ 画面は付属スクリプトで生成したテスト映像（架空の局・番組）をモックサーバーから配信したものです。</sub></p>

```mermaid
flowchart LR
  subgraph server["Windows / Linux"]
    direction TB
    tuner["チューナー"] --> bondriver["BonDriver_xxx.dll"]
    bondriver --> proxy["BonDriverProxyEx.exe<br>（1192/tcp）"]
    bondriver -.-> tunnel["または BonDriverTunnel.exe<br>（1193/tcp）"]
  end
  subgraph mac["Mac（BonView）"]
    direction TB
    demux["TS 分離"] --> decode["デコード"] --> present["映像・音声の同期表示"]
  end
  proxy -- "TCP/LAN" --> demux
  tunnel -. "TCP/LAN" .-> demux
```

## 目次

- [特徴](#特徴)
- [動作環境](#動作環境)
- [ダウンロード](#ダウンロード)
- [ビルドとインストール](#ビルドとインストール)
- [iOS / iPadOS 版](#ios--ipados-版)
- [サーバー側の準備](#サーバー側の準備)
- [BonView の設定](#bonview-の設定)
- [使い方](#使い方)
- [コマンドラインツール bdpcat](#コマンドラインツール-bdpcat)
- [番組表のサイレント更新](#番組表のサイレント更新)
- [番組表の MCP サーバー](#番組表の-mcp-サーバー)
- [チューナーなしで試す](#チューナーなしで試す)
- [トラブルシューティング](#トラブルシューティング)
- [構成](#構成)
- [今後の予定](#今後の予定)
- [注意事項](#注意事項)
- [ライセンス](#ライセンス)

## 特徴

- **2 種類のサーバーに対応**
  - BonDriverProxy / BonDriverProxyEx / BonDriverProxy_Linux（BdpPacket プロトコル互換、チャンネルロック、Wake on LAN）
  - BonDriverTunnel（xtne6f 版。切断時の自動再接続とコマンド再送に対応。BonDriverLocalProxy との多段接続も可）
  - Windows 用の `BonDriver_Proxy.ini`、Linux 用の `BonDriver_Proxy.so.conf`、BonDriver_Tunnel 用の `BonDriver_*.ini` をそのまま読み込めます。
- **ネイティブのデコードと表示**
  - H.264 / HEVC は VideoToolbox でハードウェアデコードします。
  - MPEG-2 は FFmpeg でデコードし、bwdif でインターレースを解除して 59.94p で表示します。CPU 負荷を下げたいときは設定で 29.97p に切り替えられます。
  - 映像と音声は `AVSampleBufferRenderSynchronizer` で同期させます。ネットワークの揺らぎは自動で吸収します。
- **放送の情報を表示**
  - PAT / PMT / SDT / EIT（現在と次の番組）/ TOT を解析し、局名・番組名・放送時刻を表示します。文字は ARIB STD-B24 の 8 単位符号に対応しています。
  - 複数のサービス（マルチ編成）、複数の音声、二重音声（主 / 副 / 主+副）を切り替えられます。
  - ARIB 字幕を、放送どおりの位置・大きさ・色で表示します。ルビ、外字（DRCS）、文字スーパー（速報など）にも対応しています。ツールバーの字幕ボタンか ⌥⌘C で表示を切り替えます。
  - 表示 > 字幕 で「下部にまとめて表示」（文字だけを映像の下部に表示）にも切り替えられます。複数の言語がある番組では、ここで言語を選べます。文字スーパーは字幕の設定に関係なく表示します。
- **チャンネルスキャン**
  - 全チャンネルを順に選局し、放送のあるチャンネルだけを局名一覧にします。
- **番組表**
  - EIT（番組配列情報）から最大 8 日分の番組表を表示します（表示 > 番組表、⌘E）。ジャンル別の色分け、番組の詳細（出演者など）、クリックで選局ができます。
  - 「番組表を取得」で、BonDriver サーバーに視聴とは別の接続を開き、チャンネルを順に切り替えながら全局の番組表を取得します。視聴は中断しません。空きチューナーが 1 つ必要です（取得側はチャンネルロック 0 で接続します）。視聴中のチューナーが使われたことを検出した場合は取得を中止し、元のチャンネルに戻します。
  - 視聴中のチャンネルの番組表は、チューナーが 1 つでも自動で集めます。設定で「自動取得」を有効にすると、接続中 6 時間ごとに取得します。データはプロファイルごとに `~/Library/Application Support/BonView/EPG/` に保存します。
  - `BonView --update-epg` で、画面を表示せずに番組表だけを更新できます。設定の「BonView を開いていないときも番組表を更新する」をオンにすると、これを 1 時間ごとに確認・実行して、BonView を開いていなくても番組表を新しく保ちます（[詳しく](#番組表のサイレント更新)）。
- **局ロゴ**
  - 放送で送られる局ロゴを視聴中のチャンネルと番組表の取得中に自動で集め、チャンネル一覧・サービス一覧・番組表に表示します。
  - 地上デジタルのロゴは各局の CDT で数分おきに送られるので、表示されるまでしばらくかかることがあります。
  - BS / CS のロゴは、NHK BS と同じ中継（BS15/TS1）のエンジニアリングサービスで「全受信機共通データ」として、ダウンロードの期間中にだけまとめて送られます。その中継を視聴しているか番組表の取得で開いているときに流れてくると、BS・CS の全局ぶんがまとめて手に入ります（期間の外では何日か揃わないことがあります）。
  - 集めたロゴは `~/Library/Application Support/BonView/Logos.json` に保存し、すべてのプロファイルで共有します。
- **HaijinW 版 BonDriverProxyEx のサーバー側スクランブル解除（B25）に対応**
  - 解除を要求するフラグを送ります。詳しくは [B25 について](#bondriverproxyex-を使う場合推奨) を参照してください。
- **TS ファイルの再生**
  - 録画済みの `.ts` / `.m2ts` を開けます。Finder の「このアプリケーションで開く」や、`BonView.app/Contents/MacOS/BonView file.ts` からも開けます。
- **コマンドラインクライアント `bdpcat`**
  - チャンネル一覧の表示、TS の保存、ストリーム情報の表示、チャンネルスキャンができます。
- **番組表の MCP サーバー `bonview-mcp`**
  - BonView が保存した番組表を、Claude などの AI アシスタントから検索・参照できます（[詳しく](#番組表の-mcp-サーバー)）。

## 動作環境

| | |
|---|---|
| OS | macOS 14 Sonoma 以降。配布しているアプリは Apple シリコン専用です（Intel Mac はソースからビルドしてください） |
| ビルド | Xcode 16 以降（Swift 6 ツールチェーン）。ソースからビルドする場合のみ |
| ライブラリ | [FFmpeg](https://ffmpeg.org/) 9.0.2（ビルド時に自動でダウンロード・ビルドして `.app` に同梱。インストール不要） |
| サーバー | BonDriverProxyEx / BonDriverProxy / BonDriverProxy_Linux / BonDriverTunnel のいずれか |

> [!NOTE]
> 同梱する FFmpeg は macOS 14 以降向けに、ビルドする Mac のアーキテクチャ（Apple シリコンまたは Intel）でビルドします。

## ダウンロード

[Releases](https://github.com/shigeya-t/bonview/releases) から `BonView-<版>-macOS-arm64.zip` をダウンロードし、展開した `BonView.app` を「アプリケーション」フォルダに移して開いてください。

- Apple シリコンの Mac 用です。Developer ID で署名し、Apple の公証（notarization）を受けているので、そのまま開けます。
- FFmpeg は同梱しているので、別にインストールする必要はありません。
- Intel Mac の場合は、次の「ビルドとインストール」の手順でビルドしてください。
- iPhone / iPad 版は TestFlight でテストしています（[iOS / iPadOS 版](#ios--ipados-版)）。

## ビルドとインストール

```bash
git clone https://github.com/shigeya-t/bonview.git
cd bonview
scripts/bundle.sh            # build/BonView.app を作成（アドホック署名）
open build/BonView.app
```

- `/Applications` に置きたい場合は `build/BonView.app` をコピーしてください。
- `scripts/bundle.sh` は、まず `scripts/build_ffmpeg.sh` で FFmpeg のソースを [ffmpeg.org](https://ffmpeg.org/releases/) からダウンロード（SHA-256 を照合）し、BonView に必要なデコーダー（MPEG-2 / H.264 / HEVC / AAC）とフィルターだけを有効にして `build/ffmpeg` にビルドします（初回のみ、1 分ほど）。できた dylib は `BonView.app/Contents/Frameworks` にコピーします。
- 別の FFmpeg を使う場合は、`FFMPEG_PREFIX=$(brew --prefix ffmpeg) scripts/bundle.sh` のように指定します。この場合 FFmpeg は同梱せず、その場所から読み込みます。
- バンドル ID（既定は `io.github.shigeya-t.BonView`）は `BUNDLE_ID=io.github.yourname.BonView scripts/bundle.sh` で変えられます。設定（UserDefaults）はバンドル ID ごとに別になります。
- 配布用には `scripts/package_release.sh` を使います。`build/release/` に、アプリの zip、同梱した FFmpeg のソース（`ffmpeg-<版>.tar.xz`）、その説明（`FFmpeg-SOURCE.txt`）、`SHA256SUMS.txt` を作ります。LGPL の条件を満たすため、GitHub のリリースにはこれらをすべて添付してください（アップロードはしません。最後に `gh release create` のコマンドを表示します）。
- 配布する `.app` は Developer ID で署名し、Apple の公証（notarization）を受けます。そうしないと、ダウンロードしたアプリを Gatekeeper がブロックします。準備は次の 2 つです。
  1. Developer ID の署名。次のどちらかです。
     - **クラウド管理の証明書**（Xcode にチームのアカウントを登録してあれば、証明書のファイルは要りません。Admin の権限でも使えます）: `DEVELOPMENT_TEAM=<チーム ID>` を付けて実行します。アプリを `.xcarchive` の形にして `xcodebuild -exportArchive`（`method = developer-id`）で署名し直します。
     - **キーチェーンの Developer ID Application 証明書**（作れるのは Account Holder だけ）: 見つかれば自動で使います（`SIGN_IDENTITY` で指定することもできます）。
  2. 公証用の認証情報を保存する。`xcrun notarytool store-credentials bonview-notary --apple-id <Apple ID> --team-id <チーム ID>`（パスワードは App 用パスワード）。CI では `NOTARY_KEY` / `NOTARY_KEY_ID` / `NOTARY_ISSUER`（App Store Connect API キー）も使えます。

  ```bash
  NOTARY_PROFILE=bonview-notary DEVELOPMENT_TEAM=<チーム ID> scripts/package_release.sh
  ```

  で、署名（Hardened Runtime）→ 公証 → staple まで行います。
  - どちらの署名方法も使えないときはアドホック署名になり、警告を出します（配布には向きません）。
- アイコンは `swift scripts/make_icon.swift` で作り直せます。

開発中は次のコマンドも使えます。

```bash
scripts/build_ffmpeg.sh      # 同梱用 FFmpeg を build/ffmpeg にビルド（swift build の前に一度）
swift build                  # すべてのターゲットをビルド
swift test                   # ユニットテスト（ffmpeg CLI があればデコードテストも実行。FFMPEG_CLI で場所を指定可）
swift run BonView            # .app を作らずに起動
```

## iOS / iPadOS 版

iPhone / iPad 用のアプリもあります（iOS 17 以降、Apple シリコンのシミュレーターまたは実機）。macOS 版と同じモジュール（`BonDriver` / `TSCore` / `MediaCore` / `ChannelScan`）とアプリのモデル（`Shared/`）を使い、画面だけを iOS 用に作っています。

- 縦向きでは映像の下に操作ボタンとパネル（チャンネル / 番組 / 音声・字幕 / 情報）、iPhone の横向きでは全画面（タップで操作ボタン）、iPad の横向きでは右にパネルを表示します。
- 全画面ボタンで横向きの全画面にします（端末を縦に持っていても横向きに固定）。全画面に入ったときやチャンネル・番組が変わったときは、チャンネル名と番組情報（時間・進み具合・概要・次の番組）を数秒表示してから隠します。画面をタップするともう一度表示します。
- サーバーの登録、チャンネルスキャン、番組表、字幕・文字スーパー、音声切替、TS ファイルの再生（「ファイル」から）に対応しています。スクリーンショットと Wake on LAN（ブロードキャストの送信に Apple の許可が必要）は macOS 版のみです。
- 初めて LAN 上のサーバーに接続するとき、「ローカルネットワーク」へのアクセスの許可を求められます。許可しないと接続できません。
- ほかのアプリに切り替えたり画面をロックしたりしても、音声の再生を続けます（映像のデコードは止めます）。再生中にホームへ戻ると、映像はピクチャ・イン・ピクチャで表示されます。コントロールセンターやロック画面から一時停止・チャンネル切り替えができ、一時停止すると切断してチューナーを空けます。
- 設定の「バックグラウンドで音声を再生」をオフにすると、バックグラウンドに移ったときに切断し（チューナーを空けます）、戻ると再接続します。

### TestFlight

iOS / iPadOS 版は TestFlight でベータ版をテストしています（App Store では配布していません）。

- 参加するには、iPhone / iPad に Apple の [TestFlight](https://apps.apple.com/jp/app/testflight/id899247664) アプリを入れ、招待リンクを開きます。一般向けの招待リンクは準備ができたらここに載せます。
- ベータ版はビルドごとに 90 日で期限が切れます。新しいビルドは TestFlight アプリから更新してください。
- 不具合の報告は TestFlight アプリのフィードバック、または GitHub の Issues へお願いします。
- バージョンは macOS 版と同じ番号です（例: 0.1.3 (4)）。

### ソースからビルドする

Xcode でビルドすることもできます。

```bash
brew install xcodegen                           # Xcode プロジェクトの生成に使います
scripts/build_ios.sh                            # iOS 用 FFmpeg をビルド → iOS/BonView-iOS.xcodeproj を生成 → シミュレーター用にビルド
GENERATE_ONLY=1 DEVELOPMENT_TEAM=<チーム ID> scripts/build_ios.sh   # 実機用: プロジェクトだけ作り、Xcode で開いて実行
```

- `scripts/build_ffmpeg_ios.sh` が、macOS 版と同じ版・同じ構成の FFmpeg を実機（arm64）とシミュレーター（arm64）向けにビルドし、`build/ffmpeg-ios/lib*.xcframework`（動的フレームワーク）を作ります。アプリの `Frameworks` に同梱します。`Package.swift` はこれがあるときだけ iOS 用に使います。

### iCloud での設定の共有

BonDriver サーバーの一覧、チャンネル一覧（スキャン結果・並び順・非表示）、前回のチャンネル、字幕の表示と番組表の自動取得の設定を、同じ Apple アカウントの Mac・iPhone・iPad で共有します（iCloud のキー値ストア）。音量・デコード・インターレース解除・スクリーンショットの設定は端末ごとです。設定画面の「iCloud で設定を同期」で切り替えられます。

番組表のデータと局ロゴも、iCloud Drive を通して共有します（設定の「番組表と局ロゴも共有」、iCloud Drive がオンのときだけ）。各端末は 1 時間ごとと番組表の取得のあとに自分のデータを送り、ほかの端末のデータを取り込みます。Mac で番組表を取得（サイレント更新を含む）しておけば、iPhone・iPad でも番組表を見られます。BS・CS の局ロゴのように、ダウンロード期間にしか受信できないものも共有されます。同じ番組について内容が食い違うときは、より先の日時まで番組表が届いている側のデータを使います。

- 初めて同期するときは、サーバーの一覧は各端末のものを合わせ、それ以外は iCloud にある値を使います。
- iCloud を使うには、iCloud の権限（entitlement: キー値ストアと iCloud Drive のコンテナ `iCloud.<バンドル ID>`）付きで署名したアプリが必要です。iOS 版は Xcode で `DEVELOPMENT_TEAM` を指定してビルドすれば有効になります。Mac 版は `scripts/package_release.sh` を `DEVELOPMENT_TEAM` 付きで実行した配布版で有効になります（App ID に iCloud の機能が必要です。iOS 版を Xcode の自動署名でビルドすると有効になります）。キーチェーンの証明書で署名する場合は `ICLOUD_TEAM=<チーム ID> PROVISIONING_PROFILE=<iCloud 付きの Developer ID プロファイル>` を指定します。
- `scripts/bundle.sh` で作るアドホック署名の Mac 版は iCloud を使えず、設定はその Mac だけに保存されます。

## サーバー側の準備

チューナーをつないだ Windows（または Linux）マシンに、次のどちらかを用意します。

### BonDriverProxyEx を使う場合（推奨）

[HaijinW 版 BonDriverProxyEx](https://github.com/HaijinW/BonDriverProxyEx) を使うと、**サーバー側でスクランブルを解除**したうえで Mac に送れます。

1. `BonDriverProxyEx.exe` と同じフォルダに、`B25Decoder.dll` と使いたい BonDriver を置きます。32bit / 64bit は exe と揃えてください。
2. exe と同じ名前の `BonDriverProxyEx.ini` を作ります。

```ini
[OPTION]
; 既定の 127.0.0.1 では外部から接続できません。サーバーの LAN 側 IP を指定します
ADDRESS=192.168.0.10
PORT=1192
; サーバー側でスクランブルを解除
B25=1
STRIP=1
EMM=0

[BONDRIVER]
; グループ名;DLL;DLL…  ← 空いているチューナーが自動で使われます
00=PT-T;BonDriver_PT-T0.dll;BonDriver_PT-T1.dll
01=PT-S;BonDriver_PT-S0.dll;BonDriver_PT-S1.dll

[SYSTEM]
PACKET_FIFO_SIZE=64
TS_FIFO_SIZE=64
TSPACKET_BUFSIZE=192512
```

3. Windows ファイアウォールで TCP 1192 の受信を許可し、`BonDriverProxyEx.exe` を起動します。

> [!IMPORTANT]
> HaijinW 版は、**サーバーの ini とクライアントの両方で B25 が有効なときだけ**スクランブルを解除します。BonView は既定でクライアント側の要求フラグを送ります（パケットヘッダーの予約領域 bit0。SetChannel2 で送信）。他のサーバーはこのフラグを無視します。

#### BonDriverLocalProxy と組み合わせる

Windows 側で [BonDriverLocalProxy](https://github.com/xtne6f/BonDriverLocalProxy) を使ってチューナーを共有している場合は、`[BONDRIVER]` に LocalProxy のクライアント DLL を書きます。

```
C:\DTV\
├─ BonDriverProxyEx\
│   ├─ BonDriverProxyEx.exe / BonDriverProxyEx.ini / B25Decoder.dll
│   ├─ BonDriver_Proxy_PT-T0.dll     ← LocalProxy のクライアント DLL をリネームしたもの
│   └─ BonDriver_Proxy_PT-T1.dll
└─ BonDriverProxy\
    ├─ BonDriverLocalProxy.exe
    └─ BonDriver_PT-T0.dll / BonDriver_PT-T1.dll   ← 本物の BonDriver
```

```ini
[BONDRIVER]
00=PT-T;BonDriver_Proxy_PT-T0.dll;BonDriver_Proxy_PT-T1.dll
```

- 名前の `BonDriver_Proxy?_` の `?` は優先度です（なし < 0–9 < A–Z）。
- 他のアプリ（Windows 版の視聴ソフトや録画ソフト）と同じ優先度にすると、同時には接続できません。

### BonDriverTunnel を使う場合

[BonDriverTunnel](https://github.com/xtne6f/BonDriverTunnel)（xtne6f 版）は、BonDriver をそのままネットワークに転送する軽量なサーバーです。

- `BonDriverTunnel.exe` と同じフォルダに BonDriver を置いて起動します（既定ポートは 1193）。
- **スクランブル解除はしません。** 解除済みの TS を出す BonDriver と組み合わせてください。
- 1 つの BonDriver につき、同時に接続できるクライアントは 1 つだけです。チャンネルロックはありません。
- BonDriverLocalProxy と組み合わせる場合は、LocalProxy のクライアント DLL（例: `BonDriver_Proxy0_PT-T.dll`）を exe と同じフォルダに置きます。BonView 側では ORIGIN に `Proxy0_PT-T` を指定します。

### Linux（BonDriverProxy_Linux）

[BonDriverProxy_Linux](https://github.com/u-n-k-n-o-w-n/BonDriverProxy_Linux) の `BonDriverProxy` サーバーにも接続できます。BonDriver には `.so` のフルパス（例: `/usr/local/lib/BonDriver_LinuxPT-T0.so`）を指定します。

## BonView の設定

設定（⌘,）の「BonDriver」タブで、＋を押してサーバーを追加します。

| 項目 | BonDriverProxy(Ex) | BonDriverTunnel |
|---|---|---|
| アドレス / ポート | サーバーの IP と 1192 | サーバーの IP と 1193 |
| BonDriver | ProxyEx ではグループ名（例 `PT-T`）、Proxy では DLL 名（例 `BonDriver_PT-T0.dll`） | ORIGIN：`BonDriver_*.dll` の `*`（例 `PT-T`） |
| その他 | チャンネルロック、Wake on LAN、B25 解除要求 | 送受信タイムアウト |

「読み込み…」から既存の `BonDriver_Proxy.ini` / `.so.conf` / BonDriver_Tunnel 用の ini を取り込めます。どの方式かは自動で判別します。

再生タブでは、ハードウェアデコードの有効 / 無効と、インターレース解除 (オフ / 29.97p / 59.94p) を切り替えられます。29.97p は 59.94p より動きの滑らかさが落ちますが、CPU 使用率が下がります。

## 使い方

1. ツールバー左のメニューでサーバーを選ぶと接続し、前回見ていたチャンネルを選局します。
2. 初めて接続したときは、**チューナー > チャンネルスキャン…** で放送されている局を探してください。
   - スキャン後は、チャンネルパネルが局名の一覧になります。行をつまんで（ドラッグして）並べ替えられ、⌘↑ / ⌘↓ もその順に切り替わります。右クリックメニューの「上へ移動」「先頭へ移動」などでも並べ替えられます。
   - パネル下の「物理チャンネル」にチェックを入れると、BonDriver の物理チャンネルと局名の一覧になります。
     ここで「非表示」にチェックを入れた局は、チャンネル一覧と ⌘↑ / ⌘↓ の対象から外れます。
   - 局名の前には、テレビと同じ 3 桁番号（081、082 など）を表示します。地デジではネットワーク情報（NIT）のリモコンキー番号から、BS / CS ではサービス ID から求めます。以前のバージョンでスキャンした結果には番号が出ないので、再スキャンしてください。
   - マルチ編成用のサブチャンネル（同じ物理チャンネルでメインと同じ名前の 082、083 など）は、スキャンで初めて見つかったときに自動で非表示にします。必要なら物理チャンネル一覧で表示に戻せます。
3. 右側のパネルには次の 4 つがあります。
   - **番組**：現在と次の番組
   - **チャンネル**：選局
   - **サービス**：サービス、音声、二重音声の切り替え
   - **情報**：コーデック、エラー数など

### キーボードショートカット

| 操作 | キー |
|---|---|
| 前 / 次のチャンネル | ⌘↑ / ⌘↓ |
| 接続 / 切断 | ⌘K / ⇧⌘K |
| TS ファイルを開く | ⌘O |
| 消音 | ⌥⌘M |
| 音量を上げる / 下げる | ⌘= / ⌘- |
| 字幕の表示切替 | ⌥⌘C |
| パネルの表示切替 | ⌥⌘P |
| 番組表 | ⌘E |
| 画面サイズ 20% / 25% / 33% / 50% / 67% / 75% / 100% / 150% / 200% | ⌘1 〜 ⌘9（この順） |
| 設定 | ⌘, |
| 全画面 | 映像をダブルクリック |

ツールバーのサイズ表示（例: `1920 x 1080 (100 %)`）は、映像の解像度と今の表示倍率です。クリックすると 20%〜200%（1/3、2/3 を含む 9 段階）を選べ、映像がその大きさになるようにウィンドウの大きさが変わります。100% は映像の解像度（1440×1080 の地デジなら 1920×1080）を 1 ピクセル = 1 ポイントで表示する大きさです。画面に収まらない場合は、収まる大きさまで縮めます。

ウィンドウを閉じると再生を止めて切断します。ウィンドウを開き直すと、もう一度接続します。

### ステータスバーの見方

`21Ch  13:50〜15:42 番組名 …   29.74 dB  17.16 Mbps  D:0 E:0  15:15:00`

| 表示 | 意味 |
|---|---|
| dB | 信号レベル（BonDriver が返す値） |
| Mbps | 受信ビットレート |
| D | ドロップ（連続性カウンターの不連続）の数 |
| E | エラーパケット（TEI）の数。チューナーで訂正できなかった受信エラーです |
| 時刻 | 放送の時刻（TOT） |

D と E は、選局後に最初の PAT を受け取ってから数え始めます。

## コマンドラインツール bdpcat

GUI を使わずに、接続やストリームを確認できます。

```bash
swift run bdpcat -c BonDriver_Proxy.ini --list                          # チャンネル一覧
swift run bdpcat -a 192.168.0.10 -d PT-T --scan --space 0               # チャンネルスキャン
swift run bdpcat -a 192.168.0.10 -d PT-T --epg --space 0                # スキャン後、全チャンネルの番組表を取得して表示
swift run bdpcat -a 192.168.0.10 -d PT-T --space 0 --channel 8 -t 10 --info -o out.ts
swift run bdpcat -a 192.168.0.10 -d PT-T --space 0 --channel 8 -o - | ffplay -
swift run bdpcat --tunnel -a 192.168.0.10 -d PT-T --list                # BonDriverTunnel
```

| オプション | 説明 |
|---|---|
| `--tunnel` | BonDriverTunnel で接続する（既定のポートは 1193） |
| `-c FILE` | ini / conf を読み込む（Tunnel 用の ini は自動で判別） |
| `-a` / `-p` / `-d` | アドレス / ポート / BonDriver（Tunnel では ORIGIN） |
| `--lock N` | チャンネルロックの優先度（0–255） |
| `--no-b25` | B25 解除を要求しない |
| `--list` / `--scan` / `--epg` | チャンネル一覧 / チャンネルスキャン / スキャンと番組表の取得 |
| `--space S --channel C` | 選局 |
| `-t SEC` / `-o FILE\|-` / `--info` | 受信時間 / 出力先 / 終了時にサービス・エラー数を表示 |
| `--logos DIR` | 受信した局ロゴを PNG で DIR に保存する（ロゴは数分おきに送られるので `-t 600` などと併用） |

## 番組表のサイレント更新

`--update-epg` を付けて起動すると、BonView はウィンドウも Dock のアイコンも出さずに番組表を取得して保存し、終了します。映像や音声はデコードしません。

```bash
/Applications/BonView.app/Contents/MacOS/BonView --update-epg
```

- 取得するのは「番組表を取得」と同じ範囲です。最後に使った BonDriver の全チャンネル（非表示のチャンネルを除く）と、それが受信しないバンド（BS / CS など）の別の BonDriver を回ります。先にアプリでチャンネルスキャンをしておいてください。
- サーバーにはチャンネルロック 0 で接続するので、ほかのクライアントが視聴中のチューナーは奪いません（空きチューナーがなければそのチャンネルは取得できません）。
- 保存した番組表は、次に BonView を開いたときや [MCP サーバー](#番組表の-mcp-サーバー) から使えます。
- BonView が起動しているときは何もせずに終了します（アプリの「番組表を取得」や自動取得を使ってください）。
- 更新の途中で BonView を開いても、更新が保存した番組表は失われません。アプリは保存するときにほかのプロセスが書いた分を取り込み、開いている間は 1 分ごとにファイルの変更を確認して読み直します。

| オプション | 内容 |
|---|---|
| `--profile <名前\|UUID>` | 取得の起点にする BonDriver（省略時は最後に使ったもの） |
| `--if-due` | 前回の取得から 6 時間以上たった BonDriver だけを取得する（頻繁に実行するとき向け） |
| `--quiet` | 進み具合を表示しない（エラーは標準エラー出力に表示します） |

終了コードは 0（成功・更新不要）、1（接続できないなどの失敗、または中止）、2（引数の誤り）、3（BonView の起動中、または別の更新を実行中）です。`Ctrl-C` や `SIGTERM` で止めた場合も、それまでに取得した分は保存します。

### 定期的に実行する

設定（BonView > 設定… > 再生 > 番組表）の **「BonView を開いていないときも番組表を更新する」** をオンにすると、`BonView --update-epg --if-due --quiet` を launchd のエージェントとして登録します。ログイン時と 1 時間ごとに確認し、前回の取得から 6 時間以上たった BonDriver の番組表を取得します。

- BonView の起動中は何もしません（アプリ側で取得します）。オフにするとエージェントを解除します。
- 登録したエージェントはシステム設定の「一般 > ログイン項目と機能拡張」に BonView として表示されます。そこでバックグラウンドでの実行がオフになっている場合は、設定画面に案内と「ログイン項目を開く」ボタンを表示します。
- 前回の更新の日時と結果（更新した BonDriver、またはエラー）は設定画面に表示します。更新中に BonView を開くと、取得中の BonDriver とチャンネル、進み具合も表示します。
- 進み具合は macOS のログにも出します。コンソール.app でカテゴリ `update-epg` を検索するか、次のコマンドで見られます（チャンネルごとに、取得できたか、途中で打ち切ったか、取得済みで省略したかも出します）。

  ```bash
  /usr/bin/log stream --predicate 'subsystem == "io.github.shigeya-t.BonView" AND category == "update-epg"'
  ```
- アプリ（`BonView.app`）としてビルドした場合のみ使えます（エージェントの定義 `Contents/Library/LaunchAgents/<バンドル ID>.update-epg.plist` は `scripts/bundle.sh` が作ります）。

間隔などを変えたい場合は、設定をオフにしたうえで、自分で launchd のエージェントを登録することもできます。たとえば次の内容を `~/Library/LaunchAgents/local.bonview.update-epg.plist` に保存すると、30 分ごとに確認します。

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>local.bonview.update-epg</string>
  <key>ProgramArguments</key>
  <array>
    <string>/Applications/BonView.app/Contents/MacOS/BonView</string>
    <string>--update-epg</string>
    <string>--if-due</string>
  </array>
  <key>StartInterval</key>
  <integer>1800</integer>
  <key>StandardErrorPath</key>
  <string>/tmp/bonview-update-epg.log</string>
</dict>
</plist>
```

```bash
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/local.bonview.update-epg.plist
```

やめるときは `launchctl bootout gui/$(id -u)/local.bonview.update-epg` を実行して plist を削除します。

## 番組表の MCP サーバー

`BonView.app/Contents/MacOS/bonview-mcp` は、BonView が保存した番組表を [MCP](https://modelcontextprotocol.io/)（Model Context Protocol）で提供するサーバーです。Claude などの MCP クライアントに登録すると、「今夜のドラマは？」「来週の◯◯の放送予定は？」のように番組表について質問できます。

```bash
claude mcp add bonview-epg -- /Applications/BonView.app/Contents/MacOS/bonview-mcp
```

Claude Desktop などでは、設定ファイル（`claude_desktop_config.json` など）に次のように追加します。

```json
{
  "mcpServers": {
    "bonview-epg": { "command": "/Applications/BonView.app/Contents/MacOS/bonview-mcp" }
  }
}
```

| ツール | 内容 |
|---|---|
| `list_servers` | 登録済みのサーバーと、保存されている番組表の期間・件数 |
| `list_channels` | チャンネル一覧（アプリと同じ並び順、非表示のチャンネルは除外）と放送中の番組 |
| `whats_on` | 全チャンネルの放送中の番組と次の番組（時刻を指定可能） |
| `get_schedule` | チャンネルごとの番組表（放送日 04:00〜翌 04:00、または時刻範囲） |
| `search_programs` | 番組名・概要・詳細情報のキーワード検索、ジャンル・チャンネルでの絞り込み |
| `get_program` | 番組の詳細（出演者などの詳細情報、ジャンル、音声） |

- 読み取り専用です。アプリの設定（サーバー名・チャンネルスキャン結果・並び順）と `~/Library/Application Support/BonView/EPG/` の番組表を読むだけで、ネットワークには接続せず、サーバーのアドレスも返しません。
- 番組表は BonView が放送から取得したものです。BonView で接続して番組表を取得しておいてください（アプリは数分ごとに保存します）。BonView を開かずに更新するには [サイレント更新](#番組表のサイレント更新) を使います。
- ソースからは `swift run bonview-mcp` でも起動できます（`--epg-dir`、`--defaults-domain` で読み込み先を変更できます）。

## チューナーなしで試す

付属のモックサーバーは、TS ファイルをチャンネルとして配信します。BonDriverProxy と BonDriverTunnel の両方のプロトコルに対応し、PCR に合わせて実時間で送ります。

```bash
scripts/mock_bdp_server.py --port 1192 --tunnel-port 1193 --origin PT-T ch1.ts ch2.ts
```

手元に TS ファイルがない場合は、`scripts/make_demo_ts.py` でデモ用の TS を作れます。ffmpeg のテスト映像に、ARIB 形式の局名（SDT）、番組情報（EIT 現在 / 次）、時刻（TOT）、リモコンキー番号（NIT、`--key` 指定時）を加えたものです。`--captions` を付けると、2 秒ごとに変わる字幕（位置・色・ルビ・外字の例を含む）と文字スーパーも入ります。`--schedule-days 2` を付けると、番組表用の EIT schedule（サンプル番組、最大 4 日分）も入ります。

```bash
scripts/make_demo_ts.py 21Ch.ts --sid 1056 --key 8 --name "デモテレビ" --title "デモ番組" --next "ニュース"   # 081
scripts/make_demo_ts.py 24Ch.ts --sid 1072 --key 7 --name "サンプル放送" --pattern smptehdbars --tone 660   # 071
scripts/mock_bdp_server.py --space-name "地デジ(UHF)" 21Ch.ts 24Ch.ts    # チャンネル名はファイル名（拡張子なし）
```

BonView ではアドレス `127.0.0.1` に接続します。BonDriver は任意の名前（例 `BonDriver_Mock.dll`）で、Tunnel では ORIGIN に `PT-T` を指定します。

## トラブルシューティング

**「スクランブルが解除されていません」と表示される**
- サーバーの ini が `B25=1` になっているか、`B25Decoder.dll` が exe と同じフォルダにあるか、32 / 64bit が一致しているかを確認してください。
- BonView 側の「サーバーにスクランブル解除を要求 (B25)」がオンになっているかも確認してください。
- BonDriverTunnel はスクランブルを解除しません。

**信号が 0 dB のまま、E（エラー）が増え続ける**
- そのチャンネルでは放送が受信できていません。チャンネルスキャンで、放送のあるチャンネルだけに絞り込んでください。

**「チャンネルがロックされています」**
- 優先度の高いチャンネルロックを持つ別のクライアントが、そのチューナーを使っています。

**BonDriverTunnel で「BonDriver_X.dll を開けませんでした」**
- 次の点を確認してください。
  - DLL が `BonDriverTunnel.exe` と同じフォルダにあるか
  - 32 / 64bit が一致しているか
  - BonDriverLocalProxy 経由の場合、同じ優先度の接続が他にないか

**サーバーに接続できない**
- サーバー側の `ADDRESS` が `127.0.0.1` のままになっていないか、ファイアウォールでポートを許可しているかを確認してください。
- 初回の接続時に macOS が「ローカルネットワーク」へのアクセス許可を求めます。許可していない場合は、システム設定 > プライバシーとセキュリティ > ローカルネットワーク で許可してください。

**音声や映像が途切れる**
- 情報パネルで D / E の数を確認してください。値が増え続ける場合は、受信状態かネットワーク（Wi-Fi など）に問題があります。

## 構成

Swift Package Manager の 1 つのパッケージで、次のモジュールに分かれています。

| モジュール | 内容 |
|---|---|
| `BonDriver` | IBonDriver(2/3) 相当の Swift プロトコル、BonDriverProxy クライアント、BonDriverTunnel クライアント、設定ファイルの読み込み、Wake on LAN |
| `TSCore` | TS パケットの分割と再同期、PSI/SI（PAT / PMT / SDT / EIT / TOT）、番組表データ（`EPGStore`）、PES、ARIB STD-B24 文字列と字幕 |
| `CFFmpeg` | libavcodec / libavfilter / libswresample / libswscale の薄い C ラッパー |
| `MediaCore` | デコード（VideoToolbox / FFmpeg）、PTS の管理、`AVSampleBufferRenderSynchronizer` による表示 |
| `ChannelScan` | チャンネルスキャン、番組表の取得（`EPGGrabber`） |
| `BonView` | macOS アプリ本体（`macOS/BonView`、`Info.plist` などは `macOS/Resources`） |
| `Shared/` | アプリのモデル・番組表・字幕描画など、macOS 版と iOS 版で共通のコード（macOS のターゲットからはシンボリックリンク `macOS/BonView/Shared` で参照） |
| `iOS/` | iOS / iPadOS アプリ（XcodeGen の `project.yml` と iOS 用の画面） |
| `bdpcat` | コマンドラインクライアント |
| `GuideMCP` / `bonview-mcp` | 保存された番組表を提供する MCP サーバー（stdio） |

開発者向けの詳しい説明は [AGENTS.md](AGENTS.md) にあります。

## 今後の予定

- 字幕の縦書き・点滅・スクロール、データ放送
- 録画、番組表からの予約
- リモコンやチャンネル番号キーでの選局

## 注意事項

- BonView は**スクランブル（ARIB STD-B25）を解除する機能を持ちません**。解除が必要な場合は、サーバー側の正規の手段で行ってください。
- 受信した放送の扱いは、著作権法と各放送事業者の規約に従ってください。
- BonView は、BonDriver、BonDriverProxy、BonDriverTunnel、その他の既存ソフトウェアの作者とは関係のない非公式のプロジェクトです。

## ライセンス

BonView のソースコードは [MIT License](LICENSE) で公開しています。

- BonDriverProxy のプロトコル実装は [BonDriverProxy_Linux](https://github.com/u-n-k-n-o-w-n/BonDriverProxy_Linux)（MIT License）を、BonDriverTunnel のプロトコル実装は [BonDriverTunnel](https://github.com/xtne6f/BonDriverTunnel)（MIT License）を参考に、Swift で書き直したものです。
- ARIB 外字（追加記号・追加漢字）の Unicode 対応表は [libaribcaption](https://github.com/xqq/libaribcaption)（ISC 形式のライセンス）のものを使っています（`Sources/TSCore/ARIBGaiji.swift` に著作権表示を記載）。
- `.app` に同梱する [FFmpeg](https://ffmpeg.org/) は LGPL 2.1 以降のライセンスです（GPL / nonfree の部品は有効にしていません）。動的ライブラリとして `Contents/Frameworks` に置いてあり、差し替えられます。ビルド手順（configure の設定）は `scripts/build_ffmpeg.sh` にあります。改変していないソースは、各リリースに添付しているほか、[ffmpeg.org](https://ffmpeg.org/releases/) からも入手できます。iOS 版も同じ FFmpeg を動的フレームワークとして `BonView.app/Frameworks` に同梱します（`scripts/build_ffmpeg_ios.sh`）。
- アプリの「BonView について」に、BonView・FFmpeg・libaribcaption のクレジットを表示します（`macOS/Resources/Credits.html`）。ライセンス文は `BonView.app/Contents/Resources/Licenses/` に入っています。
- `FFMPEG_PREFIX` で Homebrew の FFmpeg（GPL 構成）を使ってビルドしたバイナリを配布する場合は、GPL の条件に従う必要があります。
