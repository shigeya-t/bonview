# BonView サポート / Support

BonView は、LAN 上の BonDriverProxy(Ex) / BonDriverTunnel サーバーに接続して、日本の地上デジタル・BS・CS 放送を Mac / iPhone / iPad / Android で見るためのアプリです。

## お問い合わせ

不具合の報告・ご要望・ご質問は、GitHub の Issues にお寄せください（GitHub アカウントが必要です）。

<https://github.com/shigeya-t/bonview/issues>

報告のときは、次の情報があると調べやすくなります。

- アプリのバージョン（iPhone / iPad：設定のいちばん下の「バージョン」、Android：設定の「情報」、Mac：BonView > BonView について）
- 端末と OS のバージョン（例：iPhone 17 / iOS 27.2）
- サーバーの種類（BonDriverProxy / BonDriverProxyEx / BonDriverTunnel）と、BonDriver の名前
- 何をしたときに、どうなったか

サーバーのアドレスや設定ファイルの中身など、公開したくない情報は書かないでください。

## はじめに必要なもの

- チューナーをつないだ Windows / Linux の PC で動く **BonDriverProxy(Ex)**（ポート 1192）または **BonDriverTunnel**（ポート 1193）。
- スクランブル解除（B25）はサーバー側で行います。BonView 自体はチューナーにもスクランブル解除にも対応していません。
- iPhone / iPad / Android 端末とサーバーが同じ LAN にあること。

設定の手順は README の「使い方」をご覧ください：<https://github.com/shigeya-t/bonview#readme>

## よくある質問

**接続できない（iPhone / iPad）**
初めて接続するときに「ローカルネットワーク上のデバイスの検出と接続」の許可を求められます。許可しなかった場合は、iPhone の「設定 > プライバシーとセキュリティ > ローカルネットワーク」で BonView をオンにしてください。サーバーのアドレス・ポート、サーバー側のファイアウォールも確認してください。

**接続できない（Android）**
Android 17 以降では、初めて接続するときに「付近のデバイス」の許可を求められます。許可しなかった場合は、Android の設定 > アプリ > BonView > 権限 で「付近のデバイス」を許可してください。

**映像が出ない／「スクランブル」と表示される**
サーバー側でスクランブル解除ができていません。サーバーの設定（B25 の解除）を確認してください。

**チャンネルが出てこない**
設定 > チャンネルスキャン… でスキャンしてください。地デジ・BS・CS のチューニング空間ごとにスキャンします。

**番組表が空**
番組表は放送から取得します。設定の「番組表を取得」を使うと、サーバーに別の接続を開いて各チャンネルの番組表を集めます（空きチューナーが 1 つ必要です）。

**広告について（iPhone / iPad 版、Android 版）**
画面下に Google AdMob のバナー広告を表示しています。全画面表示と Android TV では広告を出しません。広告とデータの扱いはプライバシーポリシーをご覧ください。

## プライバシーポリシー

<https://github.com/shigeya-t/bonview/blob/main/docs/privacy.md>

---

## English

BonView is a viewer for Japanese digital TV that connects to the user's own BonDriverProxy(Ex) or BonDriverTunnel
server on the local network. It needs such a server (running on a Windows / Linux PC with a tuner); descrambling
is done on the server.

For bug reports, requests and questions, please open an issue on GitHub:
<https://github.com/shigeya-t/bonview/issues>. Please do not post server addresses or configuration files.

Privacy policy: <https://github.com/shigeya-t/bonview/blob/main/docs/privacy.md>
