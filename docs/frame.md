# Frame 版

Frame 版は、Steam Frame（aarch64 の SteamOS）の中で常駐する KxNotifyUtils である。
Windows 版とは別の実行ファイルで、名前は `kx-notify-utils` である。

Frame 版は、PC をつながずに Frame だけで使うときにも、Windows 版と同じ流れで通知を出す。
持っている機能は次のとおりである。

- **Frame の中の通知の中継**：Frame で動くアプリの通知、Frame 本体のバッテリーの残量、外部サービスの障害検知を、Frame の XSOverlay へ出す。
- **通知の出し方の設定**：フィルタ、既定の通知設定、アプリ別ルール、睡眠時の停止を、Windows 版と同じ項目で持つ。
- **PC 版からの中継**：PC の Windows 版から届いた通知を、Frame の中で動く XSOverlay へ WebSocket で渡す。
- **ダッシュボード**：SteamVR のダッシュボードにタブを出し、状態と直近の通知を見せ、設定を変えさせる。

Windows 版との対応は次のとおりである。

| | Windows 版 | Frame 版 |
| --- | --- | --- |
| アプリの通知 | Windows の通知（WinRT） | デスクトップの通知（D-Bus） |
| 本体の状態 | システムヘルス（メモリ、GPU） | バッテリーの残量 |
| 外部サービスの障害検知 | あり | あり（PC 版がつないでいる間は PC 版に任せる） |
| フィルタ、既定の通知設定、アプリ別ルール | あり | あり（同じ項目） |
| 睡眠時の停止 | スケジュール、手動、OyasumiVR | スケジュール、手動 |
| 通知先 | PC か Frame の XSOverlay | Frame の XSOverlay |
| 設定を変える画面 | 設定ウィンドウ、ダッシュボード | ダッシュボード |
| 一時停止とおやすみモード | トレイ、ダッシュボード | ダッシュボード |
| 通知の履歴 | 履歴ウィンドウ、ダッシュボード | ダッシュボード（直近 6 件） |

以下の「PC 版からの中継」に関する節は、PC とつないで使うときの話である。Frame だけで使うなら読み飛ばしてよい。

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
2. 初回は、Frame の Settings > Developer > Pair new host を開き、ペアリングを始めておく。
3. PC 版のトレイメニューか、設定ウィンドウの通知先タブにある「Steam Frame にインストール…」を開き、「インストール」を押す。
4. 初回は、ヘッドセットに出るペアリングの確認を承認する。

SteamVR のダッシュボードの設定にも同じボタンがある。押すと、インストールの画面は PC のデスクトップに開く。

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
| `kx-notify-utils start` | 常駐を起動する。ダッシュボードから終了した常駐や、自動起動を切った常駐を戻すときに使う。アイコンの「閉じる」で消したタブも戻す |
| `kx-notify-utils stop` | 常駐を止める。自動起動の設定は変えない |
| `kx-notify-utils autostart` | 自動起動が有効かを表示する。`on` か `off` を付けると切り替える |
| `kx-notify-utils uninstall` | ユニットを止めて消す。実行ファイルと設定ファイルは残す |
| `kx-notify-utils version` | 版を表示する |

`run` は常駐の本体で、systemd のユニットが呼ぶ。

## 自動起動と、起動と終了

`install` は常駐を systemd のユーザーユニットとして登録し、自動起動を有効にする。Frame を起動してログインすると、常駐が始まる。

自動起動は次のどちらかで切り替える。切り替えても、いま動いている常駐は止まらないし、始まらない。

- ダッシュボードの設定画面の「全般」にある「Frame の起動時に自動で起動」
- `kx-notify-utils autostart on`、`kx-notify-utils autostart off`

自動起動の状態は、systemd のユニットが有効かどうかそのものである。設定ファイルには持たない。
自動更新のタイマーは、自動起動を切っても動き続ける。常駐が動いていないときの更新は、実行ファイルを置き換えるだけで、常駐を起動しない。

常駐を終えるには、設定画面の「全般」にある「KxNotifyUtils を終了」を 2 回続けて押すか、`kx-notify-utils stop` を実行する。
終えた常駐は、次のどれかで戻る。

- Frame を起動し直す（自動起動が有効な場合）
- VR のメニューの「プログラムを起動」から KxNotifyUtils を選ぶ
- `kx-notify-utils start` を実行する

「プログラムを起動」の一覧に出すために、`install` は `~/.local/share/applications/kx-notify-utils.desktop` を置く。
選ぶと `kx-notify-utils start` が走る。常駐が既に動いていて、タブも出ていれば、何も起きない。`uninstall` はこのファイルも消す。

### タブを閉じる

ダッシュボードの下に並ぶ KxNotifyUtils のアイコンへポインタを合わせると、「閉じる」のボタンが出る。
押すとタブが消え、次に SteamVR が起動するまで出ない。KxFrameControllerManager の「閉じる」と同じ動きである。

「閉じる」は常駐を終えない。消えるのはタブだけで、通知の中継は続く。通知も止めたいときは、設定画面の「KxNotifyUtils を終了」を使う。
消したタブは、SteamVR を起動し直すと戻る。すぐに戻すには、「プログラムを起動」から KxNotifyUtils を選ぶか、`kx-notify-utils start` を実行する。

閉じている間の記録は `~/.local/state/KxNotifyUtils/standby.json` に置く。

## 中継の動き

Frame の XSOverlay は、WebSocket を Frame 自身（127.0.0.1）からしか受け付けない。
Frame 版は LAN 向けに別のポート（既定は 24207）を開き、PC 版から届いたメッセージを XSOverlay の 42070 番へ渡す。

既定のポートは、XSOverlay の使うポートから離してある。
Frame の XSOverlay（Build 1.0.724 のベータで確かめた）は UDP の 42069 と WebSocket の 42070 のほかに、UI のために TCP の 42071 を 127.0.0.1 で待ち受けている。
前の版の Frame 版は中継の既定を 42071 にしていたので、XSOverlay が動いている間は待ち受けられなかった。
設定ファイルに `"port": 42071` が残っている場合は、読むときに 24207 へ読み替える。PC 版の `frame_relay_port` も同じように読み替える。

ポートをほかのプログラムが使っていて待ち受けられないときも、常駐は終えない。
Frame の中の通知とダッシュボードのタブは中継が無くても働くので、そのまま動かす。
待ち受けは 30 秒ごとに試し直し、ポートが空けば中継を始める。その間、PC 版は Frame へ UDP で通知を送る。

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

## Frame の中の通知

Frame 版は 3 つの通知元を持つ。
どの通知元の通知も、フィルタ、アプリ別ルール、整形の順に処理して Frame の XSOverlay へ送る。
この流れは Windows 版と同じもので、設定の項目と意味も同じである（[設定リファレンス](configuration.md)）。

### デスクトップの通知

Frame の中で動くアプリが出した通知を中継する。Windows 版が Windows の通知を中継するのにあたる。
Linux のアプリは、通知を D-Bus の `org.freedesktop.Notifications` というサービスへ送る。Frame 版はセッションバスからこれを受け取る。

受け取り方は、このサービスがほかにいるかで変わる。

| | サービスがほかにいる | いない |
| --- | --- | --- |
| 場面 | デスクトップモード（Plasma が受け取る） | ゲームモード |
| Frame 版のすること | バスの監視（`BecomeMonitor`）で、送られた通知の写しを読む | 自分がサービスを務めて、通知を受け取る |
| 通知の表示 | Plasma がこれまでどおり表示する | XSOverlay にだけ出る |

サービスがいないままだと、通知を送る前に機能を問い合わせて諦めるアプリがある（Chromium や Electron のアプリ）。そのため、いないときは Frame 版が代わりを務める。
サービスの名前は、ほかのサービスが取りに来たら譲る設定で持つ。譲ったあとは監視へ移り、そのサービスがいなくなれば持ち直す。
代わりを務めたくないときは `desktop.serve` を `false` にする。その場合は監視だけを行う。

アプリの識別子（フィルタとアプリ別ルールの `match_app_id` が見る値）は、通知に付いている `desktop-entry`（アプリの `.desktop` ファイルの名前）である。付いていない通知ではアプリ名を使う。
実際に届いた識別子は、ダッシュボードの「アプリ別ルール」のタブにある「観測したアプリ」で確かめられる。

本文に付いた装飾のタグ（`<b>` など）は外して文字だけにする。
アイコンは、通知に画像そのもの（`image-data`）か PNG のファイルが付いているときに出す。アイコンの名前だけが付いている通知は、既定のアイコンになる。
同じ番号を置き換える通知で、件名と本文が前と変わらないものは出さない。進み具合を表す通知が、同じ文面のまま何度も送り直されるためである。

### バッテリー

Frame 本体の残量を 60 秒ごとに読み、放電中に 20% 以下になったときと 10% 以下になったときに 1 回ずつ知らせる。
同じ段階にいる間は繰り返さない。充電を始めるか、しきい値より 5 ポイント上まで戻ると、次に下がったときにまた知らせる。
残量は `/sys/class/power_supply` から読む。PC からは分からない値なので、PC 版がつないでいる間も Frame 版が出す。

残量の通知のアプリの識別子は `kxnotifyutils.battery` である。アプリ別ルールにこの値を書くと、残量の通知だけの音や表示時間を決められる。
表示時間は、設定が 5 秒より短くても 5 秒にする。既定の表示時間（1 秒）のままでは見落としやすく、見落とすと使用中に電源が切れるためである。

### 外部サービスの障害検知

Windows 版の `sources.service_status` と同じ配信を読み、同じ条件で知らせる。
監視するサービスと取得の間隔は、Windows 版と同じ項目で変えられる。

PC 版も同じ通知を出すので、PC 版が中継につないでいる間は PC 版に任せ、Frame 版は出さない。両方が出すと同じ知らせが二重に見えるためである。
任せている間も配信は読み続ける。PC 版が切れた直後に、それまでの変化をまとめて知らせないようにするためである。

### 止めている間の通知

一時停止している間と、睡眠時の停止が働いている間は、Frame の中の通知を出さない。
その間に届いた通知は捨てる。再開したときにまとめて出すことはしない。
Frame の XSOverlay へ接続できていない間の通知も捨てる。

PC 版から中継で届く通知は、この 2 つでは止まらない。PC 版が自分の設定で止めるかどうかを決めて送ってくるためである。

## ダッシュボード

SteamVR が動いている間、ダッシュボードに「KxNotifyUtils」のタブを出す。
最初に出るのは状態のページで、次の内容を見られる。

- Frame の XSOverlay へ接続できているか
- Frame の中の通知を出しているか、止めているか（一時停止、睡眠時の停止）
- 中継につないでいる PC 版の数。中継のポートで待ち受けられていないときは「ポート 24207 で待ち受けられません」と赤で出す
- Frame 本体のバッテリーの残量
- 直近の通知 6 件。Frame の中の通知は出したアプリの名前を、PC 版から中継したものは「PC」を付けて出す。XSOverlay が受け取らなかった通知は、名前を赤で出す

行をレーザーで押すと、その通知の内容のページへ移り、件名と本文を折り返してすべて出す。「戻る」で一覧へ戻る。1 画面に収まらない本文は、左下の `<` と `>` で枚を送る。
PC 版から中継した通知の本文は、中継のメッセージに入っているもの（PC 版が切り詰めたあとのもの）である。

直近の通知はメモリにだけ持ち、常駐を起動し直すと消える。
通知の本文はログにもファイルにも残さない。

![ダッシュボードのタブ](images/frame-dashboard.png)

画像は `scripts/preview_dashboard.cr` で描いたもので、実機の画面ではない。

### ダッシュボードから設定を変える

状態のページの右上にある「設定」をレーザーで押すと、設定のページへ移る。「戻る」で状態のページへ戻る。
Frame には設定ウィンドウが無いので、設定を変える画面はここだけである。
タブの並びと名前は PC 版の設定ウィンドウに合わせてあり、同じ種類の項目は同じ名前のタブにある。

| タブ | 置いてある項目 | 設定ファイルの項目 |
| --- | --- | --- |
| 全般 | ログレベル、言語、自動で更新するか、更新を追うチャンネル、自動起動の入切、常駐の終了 | `log_level`、`language`、`update`（自動起動と終了は設定ファイルに持たない） |
| 睡眠時の停止 | スケジュール、手動のおやすみモードを続ける時間 | `sleep` |
| 監視対象 | デスクトップの通知、バッテリー、外部サービスの障害検知 | `desktop`、`battery`、`service_status` |
| 通知先 | XSOverlay の WebSocket のポート | `xsoverlay` |
| PC 版からの中継 | PC 版からの通知を受け付けるか、PC 版から自動で見つかるようにするか、PC 版から来た通知の件名へ付ける印 | `relay.enabled`、`relay.advertise`、`relay.title_prefix` |
| 既定の通知設定 | 表示時間、本文の長さ、件名のテンプレート、アイコン、不透明度、音量、音 | `defaults` |
| アプリ別ルール | フィルタ、ルールの追加と並べ替え、ルールごとの上書き | `filter`、`rules` |
| 情報 | 版 | |
| 操作 | 通知を中継する（一時停止）、おやすみモード | |

「既定の通知設定」と「アプリ別ルール」の中身は、PC 版のダッシュボードの同じタブと同じである。
PC 版にあって Frame 版に無いタブは「システムヘルス」と「SteamVR」である。前者は Windows の計測値を読む通知元で、後者は SteamVR への自動起動の登録を扱う。どちらも Frame には対象が無い。
「PC 版からの中継」は Frame 版だけのタブである。

行の操作は PC 版のダッシュボードと同じである。チェックは行を押すたびに入と切が替わり、数値は `−` と `+` で動かすか、値を押してキーボードで打つ。文字の欄は押すとキーボードが出る。

押した値は下書きへ入るだけで、動作は変わらない。右下の「保存」を押すと、検証を通してから設定ファイルへ書き、常駐を起動し直さずに反映する。PC 版の設定ウィンドウと同じ流れである。
保存していない変更がある間は「保存」のボタンに色が付く。そのまま「戻る」を押すと、いちどは知らせるだけで戻らない。続けてもういちど押すと、変更を捨てて戻る。
「テスト通知を送信」は、保存せずに、編集中の既定の通知設定で 1 件送る。
残量の 2 つのしきい値は、2 回目が 1 回目より小さい関係を保つ範囲でしか動かない。キーボードで打った値も、この範囲へ寄せる。

「操作」のタブの 2 つは、保存を待たずに、押したときに働く。設定ファイルには残らず、常駐を起動し直すと元へ戻る。
おやすみモードは、スケジュールが有効なら次の終了時刻まで、無効なら設定した時間だけ続く。Windows 版のトレイにある操作と同じ動きである。

反映の仕方は項目によって違う。

- フィルタ、既定の通知設定、アプリ別ルール、睡眠時の停止は、次の通知から使われる。
- `relay.enabled` を変えると中継を始め直すので、つないでいた PC 版はいったん切れる。入れ直したあとは PC 版のほうからつなぎ直してくる。
- 件名へ付ける印は、次に PC 版から来た通知から使われる。PC 版との接続は切れない。
- バッテリーの項目を変えると、残量の判断を最初からやり直す。新しいしきい値をすでに下回っていれば、次に残量を読んだときに知らせる。
- デスクトップの通知は、その項目を変えたときだけ作り直す。
- 障害検知は、有効のまま変えたときは設定だけを差し替え、見てきた状態を引き継ぐ。有効と無効を切り替えたときは作り直す。
- XSOverlay のポートを変えると、XSOverlay へつなぎ直す。
- 言語は、常駐を次に起動したときから使われる。
- 更新の 2 項目は、次にタイマーが更新を確かめるときから使われる。

中継のポート、共有トークン、ダッシュボードそのものの有効と無効は、画面には置いていない。
押し間違えると PC 版からつながらなくなったり、画面から元へ戻せなくなったりするためである。これらは設定ファイルで変える。

共有トークンが空のまま `relay.enabled` を入れても、中継は始まらない。ログに理由を残し、常駐は続ける。

PC 版も同じ作りのタブを出す。画面の組み立てと SteamVR へ出す手順、設定画面の部品と通知のタブは共通である（docs/architecture.md）。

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
    "port": 24207,
    "token": "（install が作る）",
    "advertise": true,
    "title_prefix": "PC: "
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
  "desktop": {
    "enabled": true,
    "serve": true
  },
  "service_status": {
    "enabled": true,
    "polling_interval_s": 60,
    "degraded_for_s": 150,
    "major_outage_for_s": 30,
    "recovered_for_s": 90,
    "services": {
      "vrchat": true, "youtube": true, "steam": true,
      "booth": false, "discord": false, "cloudflare": false, "twitch": false
    },
    "feed_url": "https://vrc-status.oxymoron.link/v1/status.json"
  },
  "filter": {
    "mode": "blacklist",
    "apps": []
  },
  "defaults": {
    "timeout_mode": "fixed",
    "timeout": 1.0,
    "dynamic_timeout": {"base": 2.0, "reading_speed": 12.0, "min": 3.0, "max": 15.0},
    "max_body_length": 200,
    "title_template": "{app_name}: {title}",
    "icon": "app",
    "opacity": 0.75,
    "volume": 0.5,
    "sound": "default"
  },
  "rules": [],
  "sleep": {
    "manual_duration_h": 8,
    "schedule": {"enabled": false, "start": "01:00", "end": "08:00"}
  },
  "dashboard": {
    "enabled": true,
    "openvr_library_path": ""
  },
  "log_level": "info",
  "language": "auto"
}
```

- **relay.enabled**：PC 版からの中継を動かすかどうか。Frame だけで使うなら `false` にしてよい。
- **relay.port**：PC 版から接続を受けるポート。既定は 24207 である。変えたときは PC 版の `frame_relay_port` も合わせる。mDNS で見つかる構成では PC 版が自動で追従する。42071 は Frame の XSOverlay が使っているので指定できず、書いても 24207 として扱う。
- **relay.token**：共有トークン。英数字と `_` と `-` の 16〜128 文字である。`relay.enabled` が `true` のとき、空のままでは常駐が起動しない。
- **relay.advertise**：mDNS で名乗るかどうか。
- **relay.title_prefix**：PC 版から来た通知の件名の頭へ付ける印。既定は `PC: ` で、件名は「PC: Discord: 新着」のようになる。Frame 版が自分で出す通知には付けないので、どちらの機器の通知かを見分けられる。空にすると付けない。32 文字までである。末尾の空白も印の一部として扱う。
- **xsoverlay.websocket_port**：Frame の XSOverlay の WebSocket API のポート。
- **update.auto_update**：タイマーからの更新を行うかどうか。
- **update.channel**：`stable` は正式リリースだけを、`test` はプレリリースも取る。
- **battery.enabled**：バッテリーの残量を知らせるかどうか。`false` でも、ダッシュボードの札には残量を出す。
- **battery.low_percent**、**battery.critical_percent**：知らせる残量（%）。1 から 99 で、`critical_percent` を `low_percent` より小さくする。
- **desktop.enabled**：デスクトップの通知を中継するかどうか。
- **desktop.serve**：通知を受け取るサービスがほかに無いとき、代わりを務めるかどうか（「デスクトップの通知」）。
- **service_status**：外部サービスの障害検知。項目は Windows 版の `sources.service_status` と同じである。前の版が書いた `{"enabled": true}` だけのセクションもそのまま読め、ほかの項目は既定値になる。
- **filter**、**defaults**、**rules**：中継する通知の絞り込みと、通知の見た目と鳴り方。項目は Windows 版と同じである。`icon` と `sound` にファイルを指定するときは、Frame の中のパスを書く。
- **sleep.schedule**、**sleep.manual_duration_h**：睡眠時の停止。項目は Windows 版と同じで、OyasumiVR 連携（`sleep.oyasumivr`）だけが無い。
- **dashboard.enabled**：ダッシュボードのタブを出すかどうか。
- **dashboard.openvr_library_path**：`libopenvr_api.so` の場所。空なら `/opt/steamvr` と OpenVR のパス設定ファイルから探す。
- **log_level**：`trace`、`debug`、`info`、`notice`、`warn`、`error`、`fatal`、`none` のいずれか。
- **language**：`auto`、`ja`、`en` のいずれか。`auto` は Steam の表示言語に従い、日本語（`japanese`）なら日本語、それ以外なら英語にする。SteamOS は Steam の表示言語を変えてもシステムのロケール（`LANG`）を変えないため、環境変数より先に `~/.steam/registry.vdf` を読む。このファイルが無い、読めない、または言語が書かれていないときだけ、環境変数（`LC_ALL`、`LC_MESSAGES`、`LANG`）に従い、日本語でなければ英語にする。Steam の表示言語を変えたら、常駐を起動し直すと反映される。

設定ファイルを手で書き換えたら `systemctl --user restart kx-notify-utils.service` で反映する。
ダッシュボードで保存した項目は、起動し直さなくても反映される（「ダッシュボードから設定を変える」）。
ダッシュボードで保存したときに書くのは、変えた項目だけである。常駐が動いている間に手で書き換えたほかの項目は、ファイルに残る。ただし動作に表れるのは起動し直したあとである。
アプリ別ルールとフィルタの一覧は、要素ごとではなく丸ごと 1 つの項目として扱う。画面でルールを 1 件でも変えると、ファイルのルールの並びは画面のもので置き換わる。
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
