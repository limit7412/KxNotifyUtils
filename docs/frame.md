# Frame 版

Frame 版は、Steam Frame（aarch64 の SteamOS）の中で常駐する KxNotifyUtils である。
Windows 版とは別の実行ファイルで、名前は `kx-notify-utils` である。

Frame 版が持つ機能は 3 つある。

- **中継**：PC の Windows 版から届いた通知を、Frame の中で動く XSOverlay へ WebSocket で渡す。
- **Frame 自身の通知**：Frame 本体のバッテリーの残量と、外部サービスの障害検知を、Frame の XSOverlay へ出す。PC をつながずに Frame だけで使うときにも働く。
- **ダッシュボード**：SteamVR のダッシュボードにタブを出し、接続の状態と直近の通知を見せる。

Frame の XSOverlay へは、Frame 版を入れなくても UDP で通知を送れる（[セットアップ手順](setup.md#steam-frame-の中の-xsoverlay-へ送る)）。
Frame 版を入れると、次の点が変わる。

| | Frame 版なし（UDP） | Frame 版あり（中継） |
| --- | --- | --- |
| 届いたかどうか | PC からは分からない | Frame の XSOverlay が動いている間だけ中継で送る。止まれば UDP に戻る |
| アプリのアイコン | 既定のアイコンに変わる | そのまま出る |
| Frame の探し方 | `frame.local` の名前を引く | Frame 版が LAN に名乗り、PC 版が探す |
| XSOverlay の API | 旧式の UDP | 現行の WebSocket |

## 入れる

入れ方は 2 つある。PC 版の画面から入れる方法と、Frame の端末で 1 行を実行する方法である。
どちらでも同じものが入る。

### PC 版から入れる

Frame の端末を開かずに、PC 版のトレイメニューか設定ウィンドウから入れられる。

1. Frame の設定で開発者モードを有効にする（Settings > System > Developer Mode）。
2. PC 版のトレイメニューか、設定ウィンドウの通知先タブにある「Steam Frame にインストール…」を開き、「インストール」を押す。
3. 初回は、Frame の Settings > Developer > Pair new host を開いておき、ヘッドセットに出るペアリングの確認を承認する。

ウィンドウには 4 つの段階が出る。

| 段階 | すること |
| --- | --- |
| Steam Frame を探す | Frame の開発者モードのサービス（32000 番）に尋ね、ログイン名を得る |
| ペアリングする | PC の公開鍵を Frame へ登録する。済んでいれば何もしない |
| Frame 版を入れる | ssh で Frame へ入り、下の `get.sh` を PC 版と同じ版で実行する |
| 共有トークンを保存する | Frame 版へ渡したトークンと Frame のホストを、PC 版の設定へ保存する |

共有トークンは PC 版が作って Frame 版へ渡すので、手で写す必要は無い。
PC 版の設定に既にトークンがあれば、それを使い回す。

ペアリングは、Valve の SteamOS Devkit Client と同じ仕組みと同じ鍵を使う。
鍵は `%LOCALAPPDATA%\steamos-devkit\steamos-devkit\devkit_rsa` にあり、無ければ作る。
SteamOS Devkit Client でペアリングを済ませた Frame では、承認は求められない。

PC には OpenSSH クライアント（`ssh` と `ssh-keygen`）が要る。Windows 10 以降には標準で入っている。
Frame のホスト鍵は確かめない。Frame のホスト鍵は初期化で変わり、IP アドレスも変わるためで、SteamOS Devkit Client も確かめていない。
同じ LAN に Frame を装う機器があると、共有トークンを渡してしまうおそれがある。信頼できない LAN では下の 1 行を使う。

「アンインストール」は、Frame のユニットと実行ファイルを消す。
Frame の設定ファイルとログ、ペアリングの鍵の登録、PC 版の共有トークンは残す。

うまくいかないときは、ウィンドウの下に出ている 1 行を Frame の端末で実行する。

### Frame の端末で入れる

Frame のデスクトップモードで Konsole を開くか、ssh で入り、次を実行する。

```
curl -fsSL https://raw.githubusercontent.com/limit7412/KxNotifyUtils/master/packaging/get.sh | bash
```

`get.sh` は GitHub Releases から配布用の tar.gz を取り、実行ファイルを `~/.local/bin/kx-notify-utils` へ置いて、systemd のユーザーユニットを登録して起動する。
sudo は使わず、ホームの外へは何も書かない。
既に入っていれば置き換えて起動し直すので、更新にもそのまま使える。

終わると共有トークンが表示される。
PC 版の設定ウィンドウを開き、通知先タブの「Frame 版の共有トークン」にこの値を入れて保存する。
トークンを入れるまで、PC 版は中継を使わず UDP で送る。

オプションは `bash` の後ろへ `-s --` を挟んで渡す。

```
... | bash -s -- --prerelease         プレリリースも含めて最も新しい版を入れる
... | bash -s -- --version 0.1.0      版を指定して入れる
... | bash -s -- --token <トークン>   共有トークンを指定して入れる
```

## コマンド

| コマンド | すること |
| --- | --- |
| `kx-notify-utils status` | 版、ユニットの状態、中継のポート、XSOverlay へ接続できるかを表示する |
| `kx-notify-utils token` | 共有トークンを表示する |
| `kx-notify-utils token --reset` | 共有トークンを作り直して常駐を起動し直す。PC 版の設定も書き換える必要がある |
| `kx-notify-utils update` | 新しい版があれば置き換えて常駐を起動し直す |
| `kx-notify-utils uninstall` | ユニットを止めて消す。実行ファイルと設定ファイルは残す |
| `kx-notify-utils version` | 版を表示する |

`run` は常駐の本体で、systemd のユニットが呼ぶ。

## 中継の動き

Frame の XSOverlay は、WebSocket を Frame 自身（127.0.0.1）からしか受け付けない。
Frame 版は LAN 向けに別のポート（既定は 42071）を開き、PC 版から届いたメッセージを XSOverlay の 42070 番へ渡す。

LAN へ開くポートなので、受け付ける相手と内容を次のように絞っている。

- 接続のときに共有トークンを確かめる。合わない接続は 401 で断る。
- 渡すのは通知の送信（`SendNotification`）と XSOverlay の情報の問い合わせ（`RequestPlatformInformation`）だけである。XSOverlay の API にはレイアウトの切り替えやメディアの操作もあるが、それらは捨てる。
- 同時に受け付ける接続は 4 本までである。

XSOverlay へ接続できていない間は、PC 版からの接続を 503 で断る。
接続を受けたまま通知を捨てると、PC 版の通知履歴に「送信済み」と出てしまうためである。
断られた PC 版は中継を使えないものとして扱い、UDP で送る。

共有トークンは通信を暗号化しない。
同じ LAN にいて通信を読める相手にはトークンが見える。
防げるのは、LAN の他の機器がトークンを知らずに通知を出すことまでである。

## Frame 自身の通知

Frame 版は、PC 版を経由しない通知を 2 種類出す。

**バッテリー**は、Frame 本体の残量を 60 秒ごとに読み、放電中に 20% 以下になったときと 10% 以下になったときに 1 回ずつ知らせる。
同じ段階にいる間は繰り返さない。充電を始めるか、しきい値より 5 ポイント上まで戻ると、次に下がったときにまた知らせる。
残量は `/sys/class/power_supply` から読む。PC からは分からない値なので、PC 版がつないでいる間も Frame 版が出す。

**外部サービスの障害検知**は、Windows 版の `sources.service_status` と同じ配信を読み、同じ条件で知らせる（[設定リファレンス](configuration.md)）。
PC 版も同じ通知を出すので、PC 版が中継につないでいる間は PC 版に任せ、Frame 版は出さない。両方が出すと同じ知らせが二重に見えるためである。
任せている間も配信は読み続ける。PC 版が切れた直後に、それまでの変化をまとめて知らせないようにするためである。
監視するサービスと待ち時間は Windows 版の既定値で、Frame 版では変えられない。

どちらも、Frame の XSOverlay へ接続できていない間の通知は捨てる。

## ダッシュボード

SteamVR が動いている間、ダッシュボードに「KxNotifyUtils」のタブを出す。
最初に出るのは状態のページで、次の内容を見られる。

- Frame の XSOverlay へ接続できているか
- 中継につないでいる PC 版の数
- Frame 本体のバッテリーの残量
- 直近の通知 6 件（PC 版から中継したものと、Frame 版が出したもの）

直近の通知はメモリにだけ持ち、常駐を起動し直すと消える。

![ダッシュボードのタブ](images/frame-dashboard.png)

画像は `scripts/preview_dashboard.cr` で描いたもので、実機の画面ではない。設定のボタンを足す前の画面である。

### ダッシュボードから設定を変える

状態のページの右上にある「設定」をレーザーで押すと、設定のページへ移る。「戻る」で状態のページへ戻る。
Frame には設定ウィンドウが無いので、ヘッドセットをかぶったまま変えたくなる項目をここへ並べてある。
構成は PC 版の設定ウィンドウに合わせてある。上にタブが並び、同じ種類の項目は PC 版と同じ名前のタブにある。

| タブ | 画面の項目 | 設定ファイルの項目 | 操作 |
| --- | --- | --- | --- |
| 全般 | 自動で更新する | `update.auto_update` | 行を押すたびに入と切が替わる |
| 全般 | 更新を追うチャンネル | `update.channel` | `<` と `>` で候補を移る |
| 監視対象 | バッテリーの残量を通知する | `battery.enabled` | 行を押すたびに入と切が替わる |
| 監視対象 | 残量の通知（1 回目） | `battery.low_percent` | `−` と `+` で 5 ずつ動かす。値を押すとキーボードで打てる |
| 監視対象 | 残量の通知（2 回目） | `battery.critical_percent` | 同上 |
| 監視対象 | 外部サービスの障害を通知する | `service_status.enabled` | 行を押すたびに入と切が替わる |
| PC 版からの中継 | PC 版からの通知を受け付ける | `relay.enabled` | 同上 |
| PC 版からの中継 | PC 版から自動で見つかるようにする | `relay.advertise` | 同上 |

「PC 版からの中継」は Frame 版だけのタブである。PC 版の設定ウィンドウには対応するタブが無い。

押した値は下書きへ入るだけで、動作は変わらない。右下の「保存」を押すと、設定ファイルへ書き、常駐を起動し直さずに反映する。PC 版の設定ウィンドウと同じ流れである。
保存していない変更がある間は「保存」のボタンに色が付く。そのまま「戻る」を押すと、いちどは知らせるだけで戻らない。続けてもういちど押すと、変更を捨てて戻る。
残量の 2 つのしきい値は、2 回目が 1 回目より小さい関係を保つ範囲でしか動かない。キーボードで打った値も、この範囲へ寄せる。

反映の仕方は項目によって違う。
`relay.enabled` を変えると中継を始め直すので、つないでいた PC 版はいったん切れる。入れ直したあとは PC 版のほうからつなぎ直してくる。
バッテリーの項目を変えると、残量の監視だけを作り直す。新しいしきい値をすでに下回っていれば、次に残量を読んだときに知らせる。
更新の 2 項目は、次にタイマーが更新を確かめるときから使われる。

ポート、共有トークン、ログの細かさ、ダッシュボードそのものの有効と無効は、画面には置いていない。
押し間違えると PC 版からつながらなくなったり、画面から元へ戻せなくなったりするためである。これらは設定ファイルで変える。

共有トークンが空のまま `relay.enabled` を入れても、中継は始まらない。ログに理由を残し、常駐は続ける。

PC 版も同じ作りのタブを出す。画面の組み立てと SteamVR へ出す手順は共通で、札の中身だけが違う（docs/architecture.md）。

画面は libcairo で描いた画素を SteamVR へ渡す。libcairo と `libopenvr_api.so` は Frame に入っているものを実行時に読み込む。
どちらかが見つからないときはタブを出さないだけで、中継と通知は続ける。
SteamVR が動いていない間は 30 秒ごとにつなぎ直す。SteamVR を起こすことはしない。

## PC 版からの探し方

Frame 版は mDNS で `_kxnotifyutils._tcp.local` のサービスを名乗り、PC 版はこれを問い合わせて Frame の IP アドレスとポートを得る。
IP アドレスを設定に書く必要は無く、ルーターの割り当てが変わっても追従する。

mDNS で見つからないときは、PC 版の設定の `frame_host`（既定は `frame.local`）と `frame_relay_port` へ接続する。
Frame 版が 5353 番を開けなかったとき（他のプログラムが共有を許さずに使っているとき）は名乗らずに中継だけを動かすので、この経路が使われる。

見つけた中継に接続できなかったときも、次の試行では設定のホストへ接続する。
同じ LAN に Frame が複数あると、別の Frame の中継が先に応えることがある。
その中継はトークンが違うので接続を拒む。自分の Frame を `frame_host` に書いておけば、そちらへつながる。

中継が受けるメッセージは 1 MiB までである。
アイコンに大きな PNG を指定していて通知がこれを超えるときは、PC 版がアイコンを省いて送る。

## 更新

systemd のタイマーが 6 時間ごとに `kx-notify-utils update --auto` を呼ぶ。
新しい版があれば、ダウンロードして SHA-256 を確かめ、実行ファイルを置き換えて常駐を起動し直す。
止めるには設定ファイルの `update.auto_update` を `false` にする。

Windows 版の更新と違い、起動に失敗したときに前の版へ戻す仕組みは無い。
新しい版が起動しなくなったときは、`get.sh` に `--version` を付けて動く版を入れ直す。

## 設定ファイル

`~/.config/KxNotifyUtils/frame.json` に置く。初回の `install` が作る。

```json
{
  "relay": {
    "enabled": true,
    "port": 42071,
    "token": "（install が作る）",
    "advertise": true
  },
  "xsoverlay": {
    "websocket_port": 42070
  },
  "update": {
    "auto_update": true,
    "channel": "stable"
  },
  "battery": {
    "enabled": true,
    "low_percent": 20,
    "critical_percent": 10
  },
  "service_status": {
    "enabled": true
  },
  "dashboard": {
    "enabled": true,
    "openvr_library_path": ""
  },
  "log_level": "info"
}
```

- **relay.enabled**：中継を動かすかどうか。
- **relay.port**：PC 版から接続を受けるポート。変えたときは PC 版の `frame_relay_port` も合わせる。mDNS で見つかる構成では PC 版が自動で追従する。
- **relay.token**：共有トークン。英数字と `_` と `-` の 16〜128 文字である。空のままでは常駐が起動しない。
- **relay.advertise**：mDNS で名乗るかどうか。
- **xsoverlay.websocket_port**：Frame の XSOverlay の WebSocket API のポート。
- **update.auto_update**：タイマーからの更新を行うかどうか。
- **update.channel**：`stable` は正式リリースだけを、`test` はプレリリースも取る。
- **battery.enabled**：バッテリーの残量を知らせるかどうか。
- **battery.low_percent**、**battery.critical_percent**：知らせる残量（%）。1 から 99 で、`critical_percent` を `low_percent` より小さくする。
- **service_status.enabled**：外部サービスの障害検知を使うかどうか。
- **dashboard.enabled**：ダッシュボードのタブを出すかどうか。
- **dashboard.openvr_library_path**：`libopenvr_api.so` の場所。空なら `/opt/steamvr` と OpenVR のパス設定ファイルから探す。
- **log_level**：`debug`、`info`、`warn`、`error` のいずれか。

設定ファイルを手で書き換えたら `systemctl --user restart kx-notify-utils.service` で反映する。
ダッシュボードで保存した項目は、起動し直さなくても反映される（「ダッシュボードから設定を変える」）。
ダッシュボードで保存したときに書くのは、変えた項目だけである。常駐が動いている間に手で書き換えたほかの項目は、ファイルに残る。ただし動作に表れるのは起動し直したあとである。
手で書き換えた設定ファイルが読めない、または検証を通らない間は、ダッシュボードで保存を押しても書かず、動作も変えない。下の帯に保存できなかったことを出し、下書きは残す。
トークンが入っているので、ファイルは所有者だけが読める権限（0600）で書く。

ログは `~/.local/state/KxNotifyUtils/logs/` に日ごとに残る。
`journalctl --user -u kx-notify-utils.service` でも読める。

## 消す

```
~/.local/bin/kx-notify-utils uninstall
rm ~/.local/bin/kx-notify-utils
rm -r ~/.config/KxNotifyUtils ~/.local/state/KxNotifyUtils
```
