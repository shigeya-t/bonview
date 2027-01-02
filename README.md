<p align="center">
  <img src="Resources/AppIcon.png" width="128" alt="BonView icon">
</p>

<h1 align="center">BonView</h1>

<p align="center">
  Windows / Linux の BonDriver サーバーにネットワーク経由で接続して、<br>
  日本のデジタル放送（ISDB-T / ISDB-S）を Mac・iPhone・iPad・Android で視聴するネイティブアプリ
</p>

<p align="center">
  <b>再エンコードなし。だから、接続もチャンネルの切り替えも瞬時。</b>
</p>

---

BonView は、チューナーをつないだ Windows / Linux マシンの **BonDriverProxy(Ex)** または **BonDriverTunnel** に LAN 経由で接続し、届いた MPEG-2 TS を手元の端末でデコードして表示します。端末側にドライバーやカードリーダーは要りません。

**放送の TS をそのまま受け取り、配信用のエンコード（トランスコード）をはさまない**のが特長です。

- **接続も選局も瞬時**：エンコーダーの起動や、配信用のデータがたまるのを待つ時間がありません。テレビのように次々とチャンネルを切り替えられます。
- **放送そのままの画質**：再圧縮による劣化がありません。
- **サーバーが軽い**：映像を変換しないので、サーバーに高性能な CPU や GPU は要りません。

そのぶん放送と同じビットレート（地デジで 1 チャンネルあたり十数 Mbps）が流れるので、家庭内 LAN での利用を想定しています。

macOS 版は[ダウンロード](#動作環境とダウンロード)して使えます。iPhone / iPad 版は [App Store](https://apps.apple.com/jp/app/bonview/id6838749673) で配布しています（広告が表示されます）。

<p>
  <a href="https://apps.apple.com/jp/app/bonview/id6838749673"><img src="https://toolbox.marketingtools.apple.com/api/v2/badges/download-on-the-app-store/black/ja-jp" height="54" alt="App Store からダウンロード"></a>
</p>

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
  subgraph mac["BonView（Mac / iPhone / iPad / Android）"]
    direction TB
    demux["TS 分離"] --> decode["デコード"] --> present["映像・音声の同期表示"]
  end
  proxy -- "TCP/LAN" --> demux
  tunnel -. "TCP/LAN" .-> demux
```

## 目次

- [特徴](#特徴)
- [はじめかた](#はじめかた)
- [動作環境とダウンロード](#動作環境とダウンロード)
- [サーバー側の準備](#サーバー側の準備)
- [使い方](#使い方)
- [番組表](#番組表)
- [番組表のサイレント更新](#番組表のサイレント更新)
- [iPhone / iPad 版](#iphone--ipad-版)
- [Android 版](#android-版)
- [iCloud での共有](#icloud-での共有)
- [番組表の MCP サーバー](#番組表の-mcp-サーバー)
- [コマンドラインツール bdpcat](#コマンドラインツール-bdpcat)
- [トラブルシューティング](#トラブルシューティング)
- [開発者向け](#開発者向け)
- [今後の予定](#今後の予定)
- [注意事項](#注意事項)
- [ライセンス](#ライセンス)

## 特徴

| | |
|---|---|
| **再エンコードなし** | 放送の TS をそのまま受け取るので、接続とチャンネルの切り替えが瞬時で、画質も放送のままです |
| **2 種類のサーバー** | BonDriverProxy / BonDriverProxyEx / BonDriverProxy_Linux（チャンネルロック、Wake on LAN）と BonDriverTunnel（xtne6f 版、切断時の自動再接続）。既存の `BonDriver_Proxy.ini` / `.so.conf` / BonDriver_Tunnel 用の ini をそのまま読み込めます |
| **ネイティブのデコード** | H.264 / HEVC は VideoToolbox、MPEG-2 は FFmpeg でデコード。インターレースを解除して 59.94p（または 29.97p）で表示します。ネットワークの揺らぎを吸収して映像と音声を同期させます |
| **放送の情報** | 局名・番組名・放送時刻、マルチ編成・複数音声・二重音声の切り替え |
| **ARIB 字幕** | 放送どおりの位置・大きさ・色で表示。ルビ、外字（DRCS）、文字スーパー（速報など）にも対応 |
| **番組表** | 最大 8 日分。視聴を止めずに全局ぶんを取得でき、BonView を開いていないときも定期的に更新できます |
| **局ロゴ** | 放送で送られる局ロゴを自動で集めて、チャンネル一覧や番組表に表示します |
| **サーバー側のスクランブル解除** | HaijinW 版 BonDriverProxyEx に B25 解除を要求できます（[詳しく](#bondriverproxyex-を使う場合推奨)） |
| **TS ファイルの再生** | 録画済みの `.ts` / `.m2ts` を開き、一時停止・早送り・早戻し・シークができます |
| **スクリーンショット** | 映像を字幕ごと PNG / JPEG で保存したり、クリップボードにコピーしたりできます（macOS 版） |
| **iPhone / iPad 版** | 同じ機能を iOS / iPadOS でも。設定・番組表・局ロゴは iCloud で端末間に共有できます |
| **Android 版** | 視聴・チャンネルスキャン・番組表・字幕・局ロゴ・バックグラウンド再生を Android でも。Android TV はリモコンで操作できます（Google Play での公開を準備中。ソースからビルドできます） |
| **AI から番組表を検索** | 付属の MCP サーバー `bonview-mcp` で、Claude などから番組表を参照できます |

## はじめかた

1. チューナーをつないだ Windows / Linux マシンで、BonDriverProxyEx（推奨）か BonDriverTunnel を動かします（[サーバー側の準備](#サーバー側の準備)）。
2. BonView を[ダウンロード](#動作環境とダウンロード)して開きます。
3. 設定（⌘,）の「BonDriver」タブで ＋ を押し、サーバーのアドレスと BonDriver を登録します（[サーバーの登録](#サーバーの登録)）。
4. ツールバーでサーバーを選んで接続し、**チューナー > チャンネルスキャン…** で放送されている局を探します。

チューナーが手元になくても、付属のモックサーバーで[動作を試せます](#チューナーなしで試す)。

## 動作環境とダウンロード

| | |
|---|---|
| OS | macOS 14 Sonoma 以降（配布版は Apple シリコン専用。Intel Mac は[ソースからビルド](#macos-版をビルドする)してください） |
| サーバー | BonDriverProxyEx / BonDriverProxy / BonDriverProxy_Linux / BonDriverTunnel のいずれか |
| iPhone / iPad | iOS / iPadOS 17 以降（[App Store](https://apps.apple.com/jp/app/bonview/id6838749673)、広告が表示されます。[iPhone / iPad 版](#iphone--ipad-版)） |
| Android | Android 9 以降、Android TV を含む（Google Play での公開を準備中で、まだ一般には配布していません。広告が表示されます。[Android 版](#android-版)） |

[Releases](https://github.com/shigeya-t/bonview/releases) から `BonView-<版>-macOS-arm64.zip` をダウンロードし、展開した `BonView.app` を「アプリケーション」フォルダに移して開いてください。

- Developer ID で署名し、Apple の公証（notarization）を受けているので、そのまま開けます。
- デコードに使う [FFmpeg](https://ffmpeg.org/) 9.0.2 はアプリに同梱しているので、別にインストールする必要はありません。
- 0.1.15 からは、新しいバージョンが出ると BonView が知らせ、そのままインストールして開き直せます（1日1回確認。**BonView > アップデートを確認…** でいつでも確認でき、設定の「アップデート」タブで自動確認を止められます）。ダウンロードしたアプリは、同じ開発者の Developer ID で署名され公証済みであることを確かめてから入れ替えます。「アプリケーション」フォルダなど、書き込める場所に置いてください。

## サーバー側の準備

チューナーをつないだ Windows（または Linux）マシンに、次のどれかを用意します。

| サーバー | ポート | スクランブル解除 | 同時接続 |
|---|---|---|---|
| [BonDriverProxyEx（HaijinW 版）](#bondriverproxyex-を使う場合推奨)（推奨） | 1192 | サーバー側で可能 | 可（空きチューナーを自動で選択、チャンネルロック） |
| [BonDriverTunnel](#bondrivertunnel-を使う場合) | 1193 | しない | BonDriver 1 つにつき 1 クライアント |
| [BonDriverProxy_Linux](#linuxbondriverproxy_linux) | 1192 | — | 可 |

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

- `BonDriverTunnel.exe` と同じフォルダに BonDriver を置いて起動します（既定のポートは 1193）。
- **スクランブル解除はしません。** 解除済みの TS を出す BonDriver と組み合わせてください。
- 1 つの BonDriver につき、同時に接続できるクライアントは 1 つだけです。チャンネルロックはありません。
- BonDriverLocalProxy と組み合わせる場合は、LocalProxy のクライアント DLL（例: `BonDriver_Proxy0_PT-T.dll`）を exe と同じフォルダに置き、BonView 側では ORIGIN に `Proxy0_PT-T` を指定します。

### Linux（BonDriverProxy_Linux）

[BonDriverProxy_Linux](https://github.com/u-n-k-n-o-w-n/BonDriverProxy_Linux) の `BonDriverProxy` サーバーにも接続できます。BonDriver には `.so` のフルパス（例: `/usr/local/lib/BonDriver_LinuxPT-T0.so`）を指定します。

## 使い方

### サーバーの登録

設定（⌘,）の「BonDriver」タブで ＋ を押してサーバーを追加します。

| 項目 | BonDriverProxy(Ex) | BonDriverTunnel |
|---|---|---|
| アドレス / ポート | サーバーの IP と 1192 | サーバーの IP と 1193 |
| BonDriver | ProxyEx ではグループ名（例 `PT-T`）、Proxy では DLL 名（例 `BonDriver_PT-T0.dll`） | ORIGIN：`BonDriver_*.dll` の `*`（例 `PT-T`） |
| その他 | チャンネルロック、Wake on LAN、B25 解除要求 | 送受信タイムアウト |

「読み込み…」から既存の `BonDriver_Proxy.ini` / `.so.conf` / BonDriver_Tunnel 用の ini を取り込めます。どの方式かは自動で判別します。

### 設定の書き出しと読み込み

「BonDriver」タブの「書き出し…」（iPhone / iPad 版と Android 版では、設定の「設定を書き出す…」）で、すべてのサーバーとそれぞれのチャンネルリスト（スキャン結果、並び順、非表示、前回のチャンネル）、表示の設定を 1 つの JSON ファイルに保存します。番組表と局ロゴは含みません。

- ファイルの形式は macOS 版、iPhone / iPad 版、Android 版で共通で、どれで書き出したものもほかの版で読み込めます。機種の移行や、iCloud を使えない Android との間の受け渡しに使えます。
- 読み込みは ini と同じ「読み込み…」（「設定ファイルから読み込む…」）から行います。確認のあと、サーバーを追加し、同じサーバーがあればチャンネルリストごと置き換えます。ファイルにないサーバーはそのまま残ります。
- その版にない設定（Android 版での Wake on LAN など）は読み飛ばします。Android 版のファイルを読み込んでも、Mac にある同じサーバーの Wake on LAN の設定は残ります。
- ファイルにはサーバーのアドレスが入ります。人に渡すときは注意してください。

### 視聴する

1. ツールバー左のメニューでサーバーを選ぶと接続し、前回見ていたチャンネルを選局します。
2. 初めて接続したときは、**チューナー > チャンネルスキャン…** で放送されている局を探します。全チャンネルを順に選局し、放送のあるチャンネルだけを局名の一覧にします。
3. 右側のパネルで、番組情報の確認や選局をします。

   | パネル | 内容 |
   |---|---|
   | 番組 | 現在と次の番組 |
   | チャンネル | 選局 |
   | サービス | サービス（マルチ編成）、音声、二重音声（主 / 副 / 主+副）の切り替え |
   | 情報 | コーデック、エラー数など |

ウィンドウを閉じると再生を止めて切断します。ウィンドウを開き直すと、もう一度接続します。

### チャンネル一覧

- 局名の前には、テレビと同じ 3 桁番号（081、082 など）を表示します。地デジではネットワーク情報（NIT）のリモコンキー番号から、BS / CS ではサービス ID から求めます。以前のバージョンでスキャンした結果には番号が出ないので、再スキャンしてください。
- 行をドラッグして並べ替えられます。右クリックメニューの「上へ移動」「先頭へ移動」なども使えます。⌘↑ / ⌘↓ はこの順にチャンネルを切り替えます。
- パネル下の「物理チャンネル」にチェックを入れると、BonDriver の物理チャンネルと局名の一覧になります。ここで「非表示」にチェックを入れた局は、チャンネル一覧と ⌘↑ / ⌘↓ の対象から外れます。
- 局名を右クリックすると、放送局のホームページ（主な放送局）を開いたり、局名を Web で検索したりできます。
- マルチ編成用のサブチャンネル（同じ物理チャンネルでメインと同じ名前の 082、083 など）は、スキャンで初めて見つかったときに自動で非表示にします。必要なら物理チャンネル一覧で表示に戻せます。

### 字幕

- ウィンドウ下の帯の「字幕」ボタン（字幕のある番組でだけ表示されます）か ⌥⌘C で表示を切り替えます。
- **表示 > 字幕** で「下部にまとめて表示」（文字だけを映像の下部に表示）にも切り替えられます。複数の言語がある番組では、ここで言語を選べます。
- 文字スーパー（速報など）は、字幕の設定に関係なく表示します。

### 局ロゴ

放送で送られる局ロゴを、視聴中のチャンネルと番組表の取得中に自動で集め、チャンネル一覧・サービス一覧・番組表に表示します。集めたロゴは `~/Library/Application Support/BonView/Logos.json` に保存し、すべてのプロファイルで共有します。

- **地上デジタル**：ロゴは各局から数分おきに送られるので、表示されるまでしばらくかかることがあります。
- **BS / CS**：ロゴは NHK BS と同じ中継（BS15/TS1）で、ダウンロードの期間中にだけ全局ぶんがまとめて送られます。その中継を視聴しているか、番組表の取得で開いているときに流れてくると手に入ります（期間の外では何日か揃わないことがあります）。

### 映像の大きさ

ツールバーのサイズ表示（例: `1920 x 1080 (100 %)`）は、映像の解像度と今の表示倍率です。クリックすると 20%〜200%（1/3、2/3 を含む 9 段階）から選べ、映像がその大きさになるようにウィンドウの大きさが変わります。

- 100% は、映像の解像度（1440×1080 の地デジなら 1920×1080）を 1 ピクセル = 1 ポイントで表示する大きさです。
- 画面に収まらない場合は、収まる大きさまで縮めます。

### 再生の設定

設定の「再生」タブで、ハードウェアデコードの有効 / 無効と、インターレース解除（オフ / 29.97p / 59.94p）を切り替えられます。29.97p は 59.94p より動きの滑らかさが落ちますが、CPU 使用率が下がります。

### スクリーンショット

**ファイル > スクリーンショットを保存**（⌘S）で表示中の映像を画像ファイルに保存し、**スクリーンショットをコピー**（⇧⌘C）でクリップボードにコピーします。

- 保存先（既定は「ピクチャ」フォルダの `BonView`）、形式（PNG / JPEG）、表示中の字幕を含めるかどうかは、設定の「再生」タブで変えられます。
- 文字スーパーは、表示されていれば常に含まれます。

### TS ファイルを開く

録画済みの `.ts` / `.m2ts` は、BonView のウインドウへのドラッグ＆ドロップ、⌘O、Finder の「このアプリケーションで開く」、または `BonView.app/Contents/MacOS/BonView file.ts` で開けます。

再生中は、映像の下に操作バーを表示します。

- 停止、早戻し、10 秒戻る、一時停止 / 再生、30 秒進む、早送りのボタンと、現在位置・全体の長さが付いたシークバーがあります。
- シークバーをドラッグしている間は、その位置の映像を表示します。一時停止中も動かせます。
- 早送り・早戻しは、押すたびに 10 倍 → 30 倍 → 60 倍と速くなり、その次は 10 倍に戻ります。音は出ません。「再生」でその位置から再生します。
- 最後まで再生すると、最後の映像のまま止まります。「再生」で最初から再生します。
- チャンネル一覧や番組表からチャンネルを選ぶと、ファイルを閉じてサーバーに接続し、そのチャンネルを選局します（切断しているときや、接続できなかったときに選んでも同じです）。

### キーボードショートカット

| 操作 | キー |
|---|---|
| 前 / 次のチャンネル | ⌘↑ / ⌘↓ |
| 接続 / 切断 | ⌘K / ⇧⌘K |
| TS ファイルを開く | ⌘O |
| 一時停止 / 再生（TS ファイル） | スペース |
| 10 秒戻る / 30 秒進む（TS ファイル） | ← / → |
| 早戻し / 早送り（TS ファイル） | ⇧← / ⇧→ |
| スクリーンショットを保存 / コピー | ⌘S / ⇧⌘C |
| 消音 | ⌥⌘M |
| 音量を上げる / 下げる | ⌘= / ⌘- |
| 字幕の表示切替 | ⌥⌘C |
| パネルの表示切替 | ⌥⌘P |
| 番組表 | ⌘E |
| 画面サイズ 20% / 25% / 33% / 50% / 67% / 75% / 100% / 150% / 200% | ⌘1 〜 ⌘9（この順） |
| 設定 | ⌘, |
| ウインドウを閉じる（テレビ・番組表・設定） | ⌘W |
| 全画面 | 映像をダブルクリック |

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

## 番組表

**ウインドウ > 番組表**（⌘E）で、最大 8 日分の番組表を表示します。ジャンル別に色分けし、番組をクリックすると詳細（出演者など）の表示や選局ができます。

- **番組検索**：ツールバーの検索欄にキーワードを入れると、これから放送する番組を、接続中のサーバーのチャンネル一覧（チャンネルスキャンで見つけたすべてのチューニング空間。非表示にしたチャンネルは除く）から探し、放送日ごとに一覧します。別のサーバーで受信するバンドの番組は、そのサーバーに切り替えてから検索してください。スペースで区切った言葉はすべて含む番組を探し、番組名・番組内容・詳細（出演者など）を対象にします。全角・半角と大文字・小文字は区別しません。
- **ジャンルで絞り込み**：「ジャンル」で選んだジャンル以外の番組を薄く表示します。検索結果もそのジャンルに絞り込みます。

番組表のデータは、次の 3 つの方法で集めます。

| 方法 | 内容 |
|---|---|
| 視聴中に自動で | 視聴中のチャンネルの番組表は、チューナーが 1 つでも自動で集めます |
| 「番組表を取得」 | サーバーに視聴とは別の接続を開き、チャンネルを順に切り替えながら全局の番組表を取得します。視聴は中断しません。設定で「自動取得」を有効にすると、接続中 6 時間ごとに取得します |
| [サイレント更新](#番組表のサイレント更新) | BonView を開いていないときに、画面を出さずに取得します |

- 「番組表を取得」には空きチューナーが 1 つ必要です（取得側はチャンネルロック 0 で接続します）。視聴中のチューナーが使われたことを検出した場合は、取得を中止して元のチャンネルに戻します。
- 番組表のデータはプロファイルごとに `~/Library/Application Support/BonView/EPG/` に保存します。

## 番組表のサイレント更新

`--update-epg` を付けて起動すると、BonView はウィンドウも Dock のアイコンも出さずに番組表を取得して保存し、終了します。映像や音声はデコードしません。

```bash
/Applications/BonView.app/Contents/MacOS/BonView --update-epg
```

- 取得するのは「番組表を取得」と同じ範囲です。最後に使った BonDriver の全チャンネル（非表示のチャンネルを除く）と、それが受信しないバンド（BS / CS など）の別の BonDriver を回ります。先にアプリでチャンネルスキャンをしておいてください。
- サーバーにはチャンネルロック 0 で接続するので、ほかのクライアントが視聴中のチューナーは奪いません（空きチューナーがなければ、そのチャンネルは取得できません）。
- BonView が起動しているときは何もせずに終了します（アプリの「番組表を取得」や自動取得を使ってください）。
- 保存した番組表は、次に BonView を開いたときや [MCP サーバー](#番組表の-mcp-サーバー) から使えます。
- 更新の途中で BonView を開いても、更新が保存した番組表は失われません。アプリは保存するときにほかのプロセスが書いた分を取り込み、開いている間は 1 分ごとにファイルの変更を確認して読み直します。

| オプション | 内容 |
|---|---|
| `--profile <名前\|UUID>` | 取得の起点にする BonDriver（省略時は最後に使ったもの） |
| `--if-due` | 前回の取得から 6 時間以上たった BonDriver だけを取得する（頻繁に実行するとき向け） |
| `--quiet` | 進み具合を表示しない（エラーは標準エラー出力に表示します） |

| 終了コード | 意味 |
|---|---|
| 0 | 成功、または更新不要 |
| 1 | 接続できないなどの失敗、または中止 |
| 2 | 引数の誤り |
| 3 | BonView の起動中、または別の更新を実行中 |

`Ctrl-C` や `SIGTERM` で止めた場合も、それまでに取得した分は保存します。

### 定期的に実行する

設定（**BonView > 設定… > 再生 > 番組表**）の **「BonView を開いていないときも番組表を更新する」** をオンにすると、`BonView --update-epg --if-due --quiet` を launchd のエージェントとして登録します。ログイン時と 1 時間ごとに確認し、前回の取得から 6 時間以上たった BonDriver の番組表を取得します。

- BonView の起動中は何もしません（アプリ側で取得します）。オフにするとエージェントを解除します。
- 登録したエージェントは、システム設定の「一般 > ログイン項目と機能拡張」に BonView として表示されます。そこでバックグラウンドでの実行がオフになっている場合は、設定画面に案内と「ログイン項目を開く」ボタンを表示します。
- 前回の更新の日時と結果（更新した BonDriver、またはエラー）を設定画面に表示します。更新中に BonView を開くと、取得中の BonDriver とチャンネル、進み具合も表示します。
- アプリ（`BonView.app`）としてビルドした場合のみ使えます（エージェントの定義 `Contents/Library/LaunchAgents/<バンドル ID>.update-epg.plist` は `scripts/bundle.sh` が作ります）。

進み具合は macOS のログにも出します（チャンネルごとに、取得できたか、途中で打ち切ったか、取得済みで省略したかも出します）。コンソール.app でカテゴリ `update-epg` を検索するか、次のコマンドで見られます。

```bash
/usr/bin/log stream --predicate 'subsystem == "io.github.shigeya-t.BonView" AND category == "update-epg"'
```

<details>
<summary>間隔を変えたい場合（自分で launchd に登録する）</summary>

設定をオフにしたうえで、自分で launchd のエージェントを登録することもできます。たとえば次の内容を `~/Library/LaunchAgents/local.bonview.update-epg.plist` に保存すると、30 分ごとに確認します。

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

</details>

## iPhone / iPad 版

iPhone / iPad 用のアプリを [App Store](https://apps.apple.com/jp/app/bonview/id6838749673) で配布しています（iOS / iPadOS 17 以降。広告が表示されます）。

<p>
  <a href="https://apps.apple.com/jp/app/bonview/id6838749673"><img src="https://toolbox.marketingtools.apple.com/api/v2/badges/download-on-the-app-store/black/ja-jp" height="54" alt="App Store からダウンロード"></a>
</p>

**できること**

- サーバーの登録、チャンネルスキャン、番組表、字幕・文字スーパー、音声の切り替え、TS ファイルの再生（サーバー名をタップして出るメニューの「TSファイルを再生…」から。再生していないときは、映像の位置にもボタンを表示します。[操作](#ts-ファイルを開く)は macOS 版と同じで、ロック画面やコントロールセンターからも操作できます）。
- [設定の書き出しと読み込み](#設定の書き出しと読み込み)（macOS 版・Android 版と共通のファイル）。
- スクリーンショットと Wake on LAN（ブロードキャストの送信に Apple の許可が必要）は macOS 版のみです。
- 画面の下に広告（Google AdMob のバナー）を表示します。全画面表示中は表示しません。macOS 版に広告はありません。

**画面**

- 縦向きでは、映像の下に操作ボタンとパネル（チャンネル / 番組 / 音声・字幕 / 情報）を表示します。iPhone の横向きでは全画面（タップで操作ボタン）、iPad の横向きでは右にパネルを表示します。
- 番組表で視聴するチャンネルを選ぶと、番組表を閉じて映像に戻ります。
- 全画面ボタンで横向きの全画面にします（端末を縦に持っていても横向きに固定）。全画面に入ったときやチャンネル・番組が変わったときは、チャンネル名と番組情報（時間・進み具合・概要・次の番組）を数秒表示してから隠します。画面をタップするともう一度表示します。

**バックグラウンド再生**

- ほかのアプリに切り替えたり画面をロックしたりしても、音声の再生を続けます（映像のデコードは止めます）。再生中にホームへ戻ると、映像はピクチャ・イン・ピクチャで表示されます。
- コントロールセンターやロック画面から一時停止・チャンネル切り替えができます。一時停止すると切断してチューナーを空けます。
- 設定の「バックグラウンドで音声を再生」をオフにすると、バックグラウンドに移ったときに切断し（チューナーを空けます）、戻ると再接続します。

**注意**

- 初めて LAN 上のサーバーに接続するとき、「ローカルネットワーク」へのアクセスの許可を求められます。許可しないと接続できません。
- 初回の起動時に、広告のためのトラッキングの許可（地域によっては Google の同意画面も）を求められます。許可しなくても、パーソナライズされない広告になるだけで、すべての機能を使えます。

### 入手とサポート

- [App Store](https://apps.apple.com/jp/app/bonview/id6838749673) からインストールしてください。新しいバージョンは App Store から更新されます。
- 不具合の報告は GitHub の Issues へお願いします。
- アプリの設定に表示されるバージョンは macOS 版と同じ番号です（例: 0.1.22）。App Store に表示されるバージョン（例: 1.1.1）とは別の番号です。
- プライバシーポリシー：[docs/privacy.md](docs/privacy.md)（開発者は個人情報を収集しません。iOS 版の広告については Google が端末の情報を受け取ります）。外部テストの審査の準備は [docs/testflight-review.md](docs/testflight-review.md)、App Store 申請の準備は [docs/app-store-review.md](docs/app-store-review.md) にまとめています。サポート：[docs/support.md](docs/support.md)。

## Android 版

Android 用のアプリです（Android 9 以降。スマートフォン・タブレット・Android TV）。Google Play での公開を準備中で、まだ一般には配布していないので、[ソースからビルド](#android-版をビルドする)してください。

**できること**

- サーバーの登録（BonDriverProxy(Ex) / BonDriverTunnel）、チャンネルスキャン、チャンネルの並べ替えと非表示、番組表、字幕・文字スーパー、音声・二重音声の切り替え、局ロゴ。
- 設定の「設定ファイルから読み込む…」で、Windows 版の `BonDriver_Proxy.ini` / `.conf`（BonDriverProxy(Ex)）や BonDriver_Tunnel の ini からサーバーを登録できます。サーバーごとに接続タイムアウト（BonDriverTunnel では送受信タイムアウトも）を 1〜120 秒で設定できます。
- [設定の書き出しと読み込み](#設定の書き出しと読み込み)（macOS 版・iPhone / iPad 版と共通のファイル）。
- 縦向きでは、映像の下に番組情報、サーバー（タップでサーバーの切り替え・TS ファイルの再生・切断・再接続）とパネル（チャンネル / 番組 / 音声・字幕 / 情報）を表示します。スマートフォンは横向きにすると全画面になります。タブレットの横向きでは、iPad と同じく映像の横にパネルを表示します。
- 映像をタップすると、停止ボタン（左下、切断してチューナーを空けます）と全画面ボタン（右下）を表示します。全画面ボタンか、映像を上にスワイプすると、縦に持ったままでも横向きの全画面にします。全画面では、タップでチャンネルと番組（次の番組も）、終了ボタンと、下に操作ボタン（前 / 次のチャンネル、停止 / 再生、消音、字幕、ピクチャー・イン・ピクチャー、番組表、設定）を表示します。全画面から開いた番組表や設定から戻ると全画面に戻ります。下にスワイプするか戻るで全画面を終了します。
- 映像を左右にスワイプすると、チャンネルを切り替えます（左で次、右で前のチャンネル）。
- チャンネル一覧で放送局を長押しすると、非表示にするほか、Apple 版と同じく放送局のホームページ（主な放送局）を開いたり、放送局名を Web で検索したりできます。
- 複数のサービスがあるチャンネルでは、チャンネルごとに前回見ていたサービスを選びます。
- 番組表の取得は Apple 版と同じく、接続中の BonDriver の全チャンネルと、それが受信しないバンド（BS / CS など）を受信する別のサーバー（BonDriver）を回ります。別のサーバーの番組表は、そのサーバーに切り替えたときに表示されます。番組表の日付をタップすると、日付を選べます。番組の詳細では局ロゴを表示し、文字を選んでコピーできます。番組表の上の 🔍 で番組を検索し、絞り込みのボタンでジャンルを選べます（Apple 版と同じ）。
- 「音声・字幕」タブで、音声（番組情報にある名前で表示）、二重音声（主 / 副 / 主+副）、字幕、音量を切り替えます。
- 設定の「インターレース解除」で、オフ / 29.97p / 59.94p を選べます。解除は GPU で行います。29.97p は動きの滑らかさが落ちますが、GPU の処理が軽くなります。
- 画面の下に広告（Google AdMob のバナー）を表示します。全画面表示とピクチャー・イン・ピクチャー、Android TV では表示しません。
- サーバー名をタップして出るメニューの「TSファイルを再生…」で、録画済みの `.ts` / `.m2ts` をサーバーの代わりに再生できます（字幕・番組情報・バックグラウンド再生・ピクチャー・イン・ピクチャーも使えます）。サーバーが未登録のとき、再生を停止したとき、接続できないときは、画面にもボタンを表示します。一時停止、早送り・早戻し、10 秒戻る / 30 秒進む、シークバーの[操作](#ts-ファイルを開く)は macOS 版と同じで、通知からも操作できます。再生中や停止中にチャンネル一覧や番組表から放送局を選ぶと、サーバーに接続してそのチャンネルを選局します。
- iCloud での共有、スクリーンショット、Wake on LAN はありません。

**Android TV**

テレビでは、リモコンだけで操作できる専用の画面になります（常に全画面）。

| ボタン | 動作 |
|---|---|
| ▲ / ▼、チャンネル +/− | チャンネル一覧の順に選局 |
| ◀ | チャンネル一覧（◀ / ▶ でチューニング空間を切り替え） |
| ▶ | 番組情報 |
| 決定 | メニュー（チャンネル、番組表、番組情報、音声・字幕、受信状態、停止 / 再生、TSファイル、設定） |
| ◀ / ▶（TS ファイルの再生中） | 10 秒戻る / 30 秒進む。一時停止・早送り・早戻しは決定ボタンのメニューか、リモコンの再生ボタンで |
| 戻る | パネルを閉じる。何も開いていなければアプリを終了（切断してチューナーを空けます） |

- 最初に「サーバーを追加」でサーバーを登録し、チャンネルスキャンをします。入力欄は決定ボタンを押すとキーボードが開きます。
- 番組表は ▲▼◀▶ で番組を選び、決定で詳細と視聴、戻るで日付・検索・ジャンル・取得のボタンに移ります。
- 広告、バックグラウンド再生、ピクチャー・イン・ピクチャーはありません。アプリを離れると切断します（TS ファイルは一時停止します）。ファイルを選ぶ機能（設定ファイルの読み込み・書き出し、TS ファイルの再生）は、対応するアプリがあるテレビでだけ表示します。

**バックグラウンド再生**

- 設定の「バックグラウンドで音声を再生」をオンにすると、ほかのアプリに切り替えたり画面を消したりしても音声の再生を続けます（映像のデコードは止めます）。ホーム画面に戻ると、映像はピクチャー・イン・ピクチャーで表示されます。
- 通知とロック画面のメディア操作から、停止・チャンネル切り替えができます。停止すると切断してチューナーを空けます。
- オフのときは、アプリを離れると切断し、戻ると再接続します。

**注意**

- Android 17 以降では、LAN 上のサーバーに接続するために「付近のデバイス」の許可を求められます。許可しないと接続できません。
- 地域によっては、初回の起動時に広告に関する Google の同意画面が表示されます。選んだ内容は設定の「広告のプライバシー設定」から変えられます。
- プライバシーポリシーは iOS 版と共通です：[docs/privacy.md](docs/privacy.md)。

## iCloud での共有

同じ Apple アカウントの Mac・iPhone・iPad の間で、設定と番組表を共有できます。

| 共有するもの | 方法 | 設定 |
|---|---|---|
| サーバーの一覧、チャンネル一覧（スキャン結果・並び順・非表示）、前回のチャンネル、字幕の表示、番組表の自動取得の設定 | iCloud のキー値ストア | 「iCloud で設定を同期」 |
| 番組表のデータと局ロゴ | iCloud Drive | 「番組表と局ロゴも共有」（iCloud Drive がオンのときだけ） |

音量・デコード・インターレース解除・スクリーンショットの設定は端末ごとです。

- 初めて同期するときは、サーバーの一覧は各端末のものを合わせ、それ以外は iCloud にある値を使います。
- 番組表と局ロゴは、各端末が 1 時間ごとと番組表の取得のあとに自分のデータを送り、ほかの端末のデータを取り込みます。Mac で番組表を取得（サイレント更新を含む）しておけば、iPhone・iPad でも番組表を見られます。BS・CS の局ロゴのように、ダウンロード期間にしか受信できないものも共有されます。
- 同じ番組について内容が食い違うときは、より先の日時まで番組表が届いている側のデータを使います。

> [!NOTE]
> iCloud を使うには、iCloud の権限付きで署名したアプリが必要です。Mac の配布版と App Store 版は対応しています。`scripts/bundle.sh` で作るアドホック署名の Mac 版は iCloud を使えず、設定はその Mac だけに保存されます。自分でビルドする場合は [iCloud を有効にしてビルドする](#icloud-を有効にしてビルドする) を参照してください。

## 番組表の MCP サーバー

`BonView.app/Contents/MacOS/bonview-mcp` は、BonView が保存した番組表を [MCP](https://modelcontextprotocol.io/)（Model Context Protocol）で提供するサーバーです。Claude などの MCP クライアントに登録すると、「今夜のドラマは？」「来週の◯◯の放送予定は？」のように番組表について質問できます。

Claude Code では次のように登録します。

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

## コマンドラインツール bdpcat

GUI を使わずに、接続やストリームを確認できます。チャンネル一覧の表示、チャンネルスキャン、番組表の取得、TS の保存、ストリーム情報の表示ができます。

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

## トラブルシューティング

**サーバーに接続できない**
- サーバー側の `ADDRESS` が `127.0.0.1` のままになっていないか、ファイアウォールでポートを許可しているかを確認してください。
- 初回の接続時に macOS が「ローカルネットワーク」へのアクセス許可を求めます。許可していない場合は、**システム設定 > プライバシーとセキュリティ > ローカルネットワーク** で許可してください。

**「スクランブルが解除されていません」と表示される**
- サーバーの ini が `B25=1` になっているか、`B25Decoder.dll` が exe と同じフォルダにあるか、32 / 64bit が一致しているかを確認してください。
- BonView 側の「サーバーにスクランブル解除を要求 (B25)」がオンになっているかも確認してください。
- BonDriverTunnel はスクランブルを解除しません。

**「チャンネルがロックされています」**
- 優先度の高いチャンネルロックを持つ別のクライアントが、そのチューナーを使っています。

**BonDriverTunnel で「BonDriver_X.dll を開けませんでした」**
- DLL が `BonDriverTunnel.exe` と同じフォルダにあるか、32 / 64bit が一致しているかを確認してください。
- BonDriverLocalProxy 経由の場合は、同じ優先度の接続が他にないかも確認してください。

**信号が 0 dB のまま、E（エラー）が増え続ける**
- そのチャンネルでは放送が受信できていません。チャンネルスキャンで、放送のあるチャンネルだけに絞り込んでください。

**音声や映像が途切れる**
- 情報パネルで D / E の数を確認してください。値が増え続ける場合は、受信状態かネットワーク（Wi-Fi など）に問題があります。

## 開発者向け

### macOS 版をビルドする

Xcode 16 以降（Swift 6 ツールチェーン）が必要です。

```bash
git clone https://github.com/shigeya-t/bonview.git
cd bonview
scripts/bundle.sh            # build/BonView.app を作成（アドホック署名）
open build/BonView.app
```

- `/Applications` に置きたい場合は `build/BonView.app` をコピーしてください。
- `scripts/bundle.sh` は、まず `scripts/build_ffmpeg.sh` で FFmpeg のソースを [ffmpeg.org](https://ffmpeg.org/releases/) からダウンロード（SHA-256 を照合）し、BonView に必要なデコーダー（MPEG-2 / H.264 / HEVC / AAC）とフィルターだけを有効にして `build/ffmpeg` にビルドします（初回のみ、1 分ほど）。できた dylib は `BonView.app/Contents/Frameworks` にコピーします。
- 同梱する FFmpeg は、macOS 14 以降向けに、ビルドする Mac のアーキテクチャ（Apple シリコンまたは Intel）でビルドします。
- 別の FFmpeg を使う場合は、`FFMPEG_PREFIX=$(brew --prefix ffmpeg) scripts/bundle.sh` のように指定します。この場合 FFmpeg は同梱せず、その場所から読み込みます。
- バンドル ID（既定は `io.github.shigeya-t.BonView`）は `BUNDLE_ID=io.github.yourname.BonView scripts/bundle.sh` で変えられます。設定（UserDefaults）はバンドル ID ごとに別になります。
- アイコンは `swift scripts/make_icon.swift` で作り直せます。

開発中は次のコマンドも使えます。

```bash
scripts/build_ffmpeg.sh      # 同梱用 FFmpeg を build/ffmpeg にビルド（swift build の前に一度）
swift build                  # すべてのターゲットをビルド
swift test                   # ユニットテスト（ffmpeg CLI があればデコードテストも実行。FFMPEG_CLI で場所を指定可）
swift run BonView            # .app を作らずに起動
```

### iOS / iPadOS 版をビルドする

```bash
brew install xcodegen                           # Xcode プロジェクトの生成に使います
scripts/build_ios.sh                            # iOS 用 FFmpeg をビルド → iOS/BonView-iOS.xcodeproj を生成 → シミュレーター用にビルド
GENERATE_ONLY=1 DEVELOPMENT_TEAM=<チーム ID> scripts/build_ios.sh   # 実機用: プロジェクトだけ作り、Xcode で開いて実行
```

- 実機と Apple シリコンのシミュレーターで動きます。macOS 版と同じモジュール（`BonDriver` / `TSCore` / `PlaybackCore` / `MediaCore` / `ChannelScan` など）とアプリのモデル（`Shared/`）を使い、画面だけを iOS 用に作っています。
- 広告は [Google Mobile Ads SDK](https://developers.google.com/admob/ios) と同意管理の UMP SDK を Swift Package Manager で使います（`iOS/project.yml`）。AdMob の ID は `iOS/AdMob.xcconfig` にあり、既定は Google のテスト用 ID です。本番の ID は `iOS/AdMob.local.xcconfig`（コミットしません）に `ADMOB_APP_ID = …` / `ADMOB_BANNER_UNIT_ID = …` と書きます。Debug ビルドは常にテスト広告を表示します。
- `scripts/build_ffmpeg_ios.sh` が、macOS 版と同じ版・同じ構成の FFmpeg を実機（arm64）とシミュレーター（arm64）向けにビルドし、`build/ffmpeg-ios/lib*.xcframework`（動的フレームワーク）を作ります。アプリの `Frameworks` に同梱します。`Package.swift` はこれがあるときだけ iOS 用に使います。

### Android 版をビルドする

JDK 17 以降、Android SDK（platform 37）と NDK r30、[Swift SDK for Android](https://www.swift.org/documentation/articles/swift-sdk-for-android-getting-started.html) と同じ版の swift.org のツールチェーン（既定は 6.4.3）が必要です。

```bash
cd android
./gradlew assembleDebug                      # app/build/outputs/apk/debug/app-debug.apk（arm64-v8a、x86_64、armeabi-v7a）
./gradlew assembleDebug -Pabis=arm64-v8a     # 1 つの ABI だけ
```

- Gradle は、まず `scripts/build_android_native.sh` で Android 用の FFmpeg（`scripts/build_ffmpeg_android.sh`、macOS 版と同じ版・同じ構成の共有ライブラリ）と、Swift のコア（`BonDriver` / `TSCore` / `ChannelScan` / `PlaybackCore`）と JNI の層（`android/native`）をビルドし、APK に入れます。画面は Kotlin と Jetpack Compose です。
- エミュレーターからは、ホストの Mac で動かしたモックサーバーに `10.0.2.2` で接続できます。
- 広告は Google Mobile Ads SDK と UMP SDK を使います（`android/app/build.gradle.kts`）。既定は Google のテスト用 ID です。本番の ID は `android/local.properties`（コミットしません。`android/local.properties.example` を参照）に `admob.appId=…` / `admob.bannerUnitId=…` と書きます。リリースビルドだけが使い、デバッグビルドは常にテスト広告を表示します。リリースの署名鍵も同じファイルに書きます。
- `scripts/build_android_core.sh --test` で、コアのテストを adb でつないだ端末（エミュレーター）で実行できます。

### 配布用パッケージを作る

```bash
NOTARY_PROFILE=bonview-notary DEVELOPMENT_TEAM=<チーム ID> scripts/package_release.sh
```

`build/release/` に、アプリの zip、同梱した FFmpeg のソース（`ffmpeg-<版>.tar.xz`）、その説明（`FFmpeg-SOURCE.txt`）、`SHA256SUMS.txt`、アプリの更新確認が読む `BonView-update.json` を作ります。LGPL の条件を満たすため、GitHub のリリースにはこれらをすべて添付してください（アップロードはしません。最後に `gh release create` のコマンドを表示します）。

アプリは `Info.plist` の `BonViewUpdateManifestURL`（`https://github.com/<リポジトリ>/releases/latest/download/BonView-update.json`、最新のリリースに添付したもの）を読み、自分の `CFBundleVersion` より新しいビルドがあれば知らせます。インストールでは zip の SHA-256、バンドル ID、ビルド番号、実行中のアプリと同じチームの Developer ID 署名と公証を確かめてから、終了時にアプリを入れ替えて開き直します。フォークで配布するときは `BonViewUpdateManifestURL` を自分のリポジトリに変えてください。アドホック署名のビルドは自動では確認・インストールしません。

配布する `.app` は Developer ID で署名し（Hardened Runtime）、Apple の公証を受けて staple します。そうしないと、ダウンロードしたアプリを Gatekeeper がブロックします。準備は次の 2 つです。

1. **Developer ID の署名**。次のどちらかです。
   - **クラウド管理の証明書**（Xcode にチームのアカウントを登録してあれば、証明書のファイルは要りません。Admin の権限でも使えます）：`DEVELOPMENT_TEAM=<チーム ID>` を付けて実行します。アプリを `.xcarchive` の形にして `xcodebuild -exportArchive`（`method = developer-id`）で署名し直します。
   - **キーチェーンの Developer ID Application 証明書**（作れるのは Account Holder だけ）：見つかれば自動で使います（`SIGN_IDENTITY` で指定することもできます）。
2. **公証用の認証情報の保存**：`xcrun notarytool store-credentials bonview-notary --apple-id <Apple ID> --team-id <チーム ID>`（パスワードは App 用パスワード）。CI では `NOTARY_KEY` / `NOTARY_KEY_ID` / `NOTARY_ISSUER`（App Store Connect API キー）も使えます。

どちらの署名方法も使えないときはアドホック署名になり、警告を出します（配布には向きません）。

### iCloud を有効にしてビルドする

iCloud を使うには、iCloud の権限（entitlement：キー値ストアと iCloud Drive のコンテナ `iCloud.<バンドル ID>`）付きで署名する必要があります。

- **iOS 版**：Xcode で `DEVELOPMENT_TEAM` を指定してビルドすれば有効になります。
- **Mac 版**：`scripts/package_release.sh` を `DEVELOPMENT_TEAM` 付きで実行した配布版で有効になります（App ID に iCloud の機能が必要です。iOS 版を Xcode の自動署名でビルドすると有効になります）。キーチェーンの証明書で署名する場合は `ICLOUD_TEAM=<チーム ID> PROVISIONING_PROFILE=<iCloud 付きの Developer ID プロファイル>` を指定します。`ICLOUD=0` を付けると iCloud なしでビルドします。

### チューナーなしで試す

付属のモックサーバーは、TS ファイルをチャンネルとして配信します。BonDriverProxy と BonDriverTunnel の両方のプロトコルに対応し、PCR に合わせて実時間で送ります。

```bash
scripts/mock_bdp_server.py --port 1192 --tunnel-port 1193 --origin PT-T ch1.ts ch2.ts
```

BonView ではアドレス `127.0.0.1` に接続します。BonDriver は任意の名前（例 `BonDriver_Mock.dll`）で、Tunnel では ORIGIN に `PT-T` を指定します。

手元に TS ファイルがない場合は、`scripts/make_demo_ts.py` でデモ用の TS を作れます。ffmpeg のテスト映像に、ARIB 形式の局名（SDT）、番組情報（EIT 現在 / 次）、時刻（TOT）、リモコンキー番号（NIT、`--key` 指定時）を加えたものです。

- `--captions`：2 秒ごとに変わる字幕（位置・色・ルビ・外字の例を含む）と文字スーパーも入れます。
- `--schedule-days 2`：番組表用の EIT schedule（サンプル番組、最大 4 日分）も入れます。
- `--audio 日本語 --audio 解説`：指定した数の音声（音の高さを変えたもの）を入れ、番組情報に音声の名前（音声コンポーネント記述子）を加えます。複数音声の切り替えを試せます。

```bash
scripts/make_demo_ts.py 21Ch.ts --sid 1056 --key 8 --name "デモテレビ" --title "デモ番組" --next "ニュース"   # 081
scripts/make_demo_ts.py 24Ch.ts --sid 1072 --key 7 --name "サンプル放送" --pattern smptehdbars --tone 660   # 071
scripts/mock_bdp_server.py --space-name "地デジ(UHF)" 21Ch.ts 24Ch.ts    # チャンネル名はファイル名（拡張子なし）
```

### 構成

Swift Package Manager の 1 つのパッケージで、次のモジュールに分かれています。

| モジュール | 内容 |
|---|---|
| `BonDriver` | IBonDriver(2/3) 相当の Swift プロトコル、BonDriverProxy クライアント、BonDriverTunnel クライアント、設定ファイルの読み込み、Wake on LAN |
| `TSCore` | TS パケットの分割と再同期、PSI/SI（PAT / PMT / SDT / EIT / TOT）、番組表データ（`EPGStore`）、PES、ARIB STD-B24 文字列と字幕 |
| `CFFmpeg` | libavcodec / libavfilter / libswresample / libswscale の薄い C ラッパー |
| `PlaybackCore` | デコード（FFmpeg / VideoToolbox）と再生のパイプライン、PTS の管理（macOS / iOS / Android で共通、Android では音声のクロックで映像を同期） |
| `MediaCore` | macOS / iOS の表示（`AVSampleBufferRenderSynchronizer` による映像と音声の同期）、スクリーンショット用の画像 |
| `ChannelScan` | チャンネルスキャン、番組表の取得（`EPGGrabber`） |
| `CoreSupport` | ロック・スレッド・文字列処理など、Android の Foundation にないものの代わり（全プラットフォームで使用） |
| `SettingsSync` / `DeviceShare` | iCloud での設定の同期 / 番組表と局ロゴの共有 |
| `AppUpdate` | macOS 版のアップデートの確認とインストール |
| `BonView` | macOS アプリ本体（`macOS/BonView`、`Info.plist` などは `macOS/Resources`） |
| `Shared/` | アプリのモデル・番組表・字幕描画など、macOS 版と iOS 版で共通のコード（macOS のターゲットからはシンボリックリンク `macOS/BonView/Shared` で参照） |
| `iOS/` | iOS / iPadOS アプリ（XcodeGen の `project.yml` と iOS 用の画面） |
| `android/` | Android アプリ（Gradle、Kotlin + Jetpack Compose。`android/native` は JNI の層の Swift パッケージ） |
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
- `.app` に同梱する [FFmpeg](https://ffmpeg.org/) は LGPL 2.1 以降のライセンスです（GPL / nonfree の部品は有効にしていません）。動的ライブラリとして `Contents/Frameworks` に置いてあり、差し替えられます。ビルド手順（configure の設定）は `scripts/build_ffmpeg.sh` と、iOS 版・Android 版と共通の `scripts/ffmpeg_common.sh` にあります。改変していないソースは、各リリースに添付しているほか、[ffmpeg.org](https://ffmpeg.org/releases/) からも入手できます。iOS 版も同じ FFmpeg を動的フレームワークとして `BonView.app/Frameworks` に同梱します（`scripts/build_ffmpeg_ios.sh`）。
- iOS 版と Android 版は広告の表示に Google Mobile Ads SDK と User Messaging Platform SDK（Google の利用規約に従うバイナリ）を使っています。
- Android 版は同じ FFmpeg を共有ライブラリ（`lib*.so`）として APK に同梱します（`scripts/build_ffmpeg_android.sh`）。Swift の標準ライブラリ・Foundation（Apache License 2.0、Runtime Library Exception 付き）、Jetpack・Kotlin（Apache License 2.0）も含みます。アプリの設定 > ライセンスにライセンス文を表示します。
- アプリの「BonView について」に、BonView・FFmpeg・libaribcaption のクレジットを表示します（`macOS/Resources/Credits.html`）。ライセンス文は `BonView.app/Contents/Resources/Licenses/` に入っています。
- `FFMPEG_PREFIX` で Homebrew の FFmpeg（GPL 構成）を使ってビルドしたバイナリを配布する場合は、GPL の条件に従う必要があります。
