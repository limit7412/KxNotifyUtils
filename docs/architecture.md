# 設計

このドキュメントは、コードを触る人が最初に読むものである。
何がどこにあるか、どの向きに依存してよいか、ソースやシンクを足すとき何を書くかを述べる。

## 2 つのコンポーネント

実装は言語の境界で 2 つに分かれる。

**NotifListenerShim** は、WinRT の `UserNotificationListener` を呼んでフラットな C API として公開する C++/WinRT の静的ライブラリである。
NVML の計測値を別スレッドで取る `nvml_monitor` も、同じライブラリに入っている。
**本体** は Crystal で書かれ、トレイ常駐、ポーリング、整形、送信、SteamVR 連携を担う。

この分割はプロセスやファイルの分割ではない。
WinRT は COM ベースの ABI であり、Crystal の C FFI から直接呼ぶには HSTRING の操作や vtable の定義や非同期ハンドラの登録が要る。
WinRT への依存を C++/WinRT のライブラリに閉じ込めることで、Crystal 側は通常の C 関数呼び出しだけで済む。

シムはビルド時に本体へリンクされ、単体のファイルとしては配布されない。
配布物は `KxNotifyUtils.exe` の 1 ファイルである。

## ディレクトリ構成

```
src/
  main.cr                          composition root（build_sources / build_sinks / 依存注入）
  frame_main.cr                    Frame 版（aarch64 の Linux 向け）の composition root とコマンド
  notify/                          中立ドメイン（他コンテキストに依存しない）
    models.cr                        Incoming、Message、Icon、DisplayHints
    history.cr                       中継した通知の直近の履歴（メモリにだけ持つ）
    repository.cr                    SourceRepository、PostRepository、IconRepository、MessageBuilder、SleepGate
    usecase.cr                       中継の 1 周期（フィルタ、ルール解決、fan-out）
    template_message_builder.cr      各ソースが継承する共通の整形（テンプレート、表示時間、アイコン）
  win_notification/                ソース実装：Windows 通知
    ffi.cr                           NotifListenerShim の lib 宣言
    ffi_client.cr                    C API を包む ShimClient 実装
    models.cr                        シムが返す JSON に対応する型、sources.windows の設定
    repository.cr                    差分検出を行う SourceRepository 実装
    usecase.cr                       共通の整形を継承した MessageBuilder
  service_status/                  ソース実装：外部サービスの障害検知
    models.cr                        配信 JSON に対応する型、sources.service_status の設定
    repository.cr                    配信の取得と、前回のレベルとの比較を行う SourceRepository 実装
    usecase.cr                       共通の整形を継承した MessageBuilder
  system_health/                   ソース実装：システムヘルス
    models.cr                        同梱する規則の定義、sources.system_health の設定
    alert_form.cr                    設定ウィンドウの入力と、規則ごとの設定との変換
    evaluator.cr                     規則の評価（平常、継続の計測中、発報中の遷移）
    rule_status.cr                   設定ウィンドウの一覧に出す、規則ごとの今の状態と計測値
    ffi.cr                           計測値の取得に使う Win32 API の lib 宣言
    nvml_ffi.cr                      シムにある NVML の取得スレッドの lib 宣言
    nvml_reader.cr                   シムから NVML の計測値を読む NvmlReader 実装
    nvml_provider.cr                 NVML の計測値を読む境界と、それを計測値の名前へ直す取得元
    page_fault_provider.cr           ハードページフォールトの累計を読む境界と、それを毎秒の回数へ直す取得元
    page_fault_reader.cr             NtQuerySystemInformation から累計を読む PageFaultReader 実装
    vrcompositor_provider.cr         SteamVR のコンポジタのログの追記分から、GPU の処理待ちの失敗を数える取得元
    repository.cr                    計測値の取得元の抽象と、状態が変わった規則を返す SourceRepository 実装
    usecase.cr                       共通の整形を継承した MessageBuilder
  xsoverlay/                       シンク実装：XSOverlay
    models.cr                        通知オブジェクトとエンベロープ、sinks.xsoverlay の設定
    websocket_repository.cr          WebSocket 送信
    udp_repository.cr                UDP 送信（レガシー）
    relay_repository.cr              Frame 版の中継への WebSocket 送信
    routing_repository.cr            PC と Steam Frame のどちらへ、どの経路で送るかの判断
  frame_relay/                     Frame 版の中継（PC 版と Frame 版の両方が使う）
    models.cr                        共有トークン、通すコマンドの絞り込み、接続直後の挨拶
    server.cr                        PC 版から受けて XSOverlay へ渡す WebSocket サーバ（Frame 版）
    discovery.cr                     mDNS で名乗る側（Frame 版）と探す側（PC 版）
  frame_install/                   PC 版から Frame 版を入れる
    models.cr                        段階と失敗の種類、Frame で流すコマンドの組み立て
    repository.cr                    Devkit のサービスと、Frame でコマンドを流す手段の抽象
    devkit_repository.cr             Devkit のサービス（ログイン名、鍵の登録）を HTTP で呼ぶ実装
    ssh_repository.cr                PC の OpenSSH クライアントで Frame へ入る実装
    command_runner.cr                外部コマンドの実行（Windows ではコンソールを出さない）
    usecase.cr                       探す、ペアリングする、入れる、の手順
    progress.cr                      画面へ出す進み具合（手順のファイバーが書き、主ループが読む）
  frame_sources/                   ソース実装：Frame 本体の状態（Frame 版）
    battery.cr                       本体のバッテリーの読み取りと、知らせるときの判断
    sources.cr                       残量を返す SourceRepository 実装とその整形、PC 版がつないでいる間は通知を任せるソース
  desktop_notification/            ソース実装：デスクトップの通知（Frame 版）
    models.cr                        desktop の設定、Notify の呼び出しから読む通知、本文とアイコンの読み替え
    nested.cr                        入れ子のデスクトップ（XSOverlay が出す Plasma）のバスを探し、見つかった数だけ監視する
    png.cr                           通知に載ってきた画素を PNG へ直す
    repository.cr                    セッションバスから通知を受け取る手順（サービスを務める、監視で読む）と SourceRepository 実装
    usecase.cr                       共通の整形を継承した MessageBuilder
  dbus/                            D-Bus（デスクトップの通知が使う）
    wire.cr                          メッセージの組み立てと解析
    connection.cr                    バスへの接続の抽象と、UNIX ソケットでつなぐ実装
  dashboard/                       SteamVR のダッシュボードのタブ（Frame 版と PC 版の両方が使う）
    models.cr                        画面へ出す内容（札、直近の通知の行、設定の項目）と、押せる場所
    frame_presenter.cr               Frame 版の状態から画面へ出す内容を作る
    pc_presenter.cr                  PC 版の状態から画面へ出す内容を作る
    settings_form.cr                 設定画面の、版に共通する部分（行の部品、画面の値の入れ物、既定の通知設定とアプリ別ルールのタブ）
    pc_settings.cr                   PC 版の設定画面の中身（設定ウィンドウと同じタブと項目、下書き、保存）
    view.cr                          内容から状態のページを描き、押せる場所を返す
    view_settings.cr                 設定のページ（タブ、行、枚の送り、下の帯のボタン）と、ページを行き来するボタン
    view_detail.cr                   通知 1 件の内容のページ（件名と本文の折り返し、枚の送り）
    icon.cr                          タブのアイコンを描く
    canvas.cr                        描画先の抽象
    cairo.cr                         libcairo を dlopen して描く Canvas 実装（Frame 版）
    gdiplus.cr                       GDI+ で描く Canvas 実装（PC 版）
    openvr_ffi.cr                    OpenVR の FnTable の宣言（IVRSystem、IVROverlay）
    overlay_repository.cr            タブを SteamVR へ出す手段の抽象
    overlay_pointer.cr               レーザーで押された位置とキーボードの結果を IVROverlay から受け取る手順（両方の版が使う）
    openvr_overlay.cr                libopenvr_api.so を dlopen して呼ぶ実装（Frame 版）
    shared_openvr_overlay.cr         SteamVR 連携の接続を借りて呼ぶ実装（PC 版）
    texture_uploader.cr              画素を GPU のテクスチャへ載せる手段の抽象
    d3d11_texture.cr                 Direct3D 11 のテクスチャを書き換える実装（PC 版）
    usecase.cr                       つなぎ直し、タブの作成、状態が変わったときの描き直し、押された場所の処理
  frame/                           Frame 版の実行環境
    paths.cr                         設定、ログ、ユニットの置き場所（XDG）
    config.cr                        frame.json の型と読み書き、検証、Windows 版の設定の形への写し
    dashboard_settings.cr            Frame 版の設定画面の中身（タブと項目、下書き、保存）
    cli.cr                           コマンドラインの解釈
    systemd.cr                       ユーザーユニットの書き出しと登録
    updater.cr                       実行ファイルの置き換えによる更新（試しの起動を含む）
    update_state.cr                  更新の進み具合と結末の記録（update-state.json）
    update_monitor.cr                設定画面へ見せる更新の状態と、「更新を確認」
  mdns/
    packet.cr                        mDNS のパケットの組み立てと解析
  sleep/                           睡眠時の停止
    models.cr                        止めている理由
    repository.cr                    外部アプリから睡眠の状態を読む Signal の抽象
    usecase.cr                       入力を合わせて睡眠中かを決める SleepGate 実装
  oyasumivr/                       OyasumiVR 連携
    models.cr                        OSCQuery の HOST_INFO とノードに対応する型、連携の状態
    mdns.cr                          OSCQuery のサービスを探すための mDNS の問い合わせと応答
    repository.cr                    サーバの発見と睡眠モードの読み取りを行う Signal 実装
  steamvr/                         SteamVR 連携
    ffi.cr                           openvr_api の lib 宣言と FnTable
    repository.cr                    OpenVR 呼び出しと vrmanifest 書き出しの抽象
    openvr_repository.cr             openvr_api.dll を動的ロードする実装
    usecase.cr                       vrmanifest の生成、登録と解除、移動の検知
  config/                          設定
    models.cr                        設定スキーマ、defaults と rules の継承解決
    repository.cr                    設定ファイルの読み書き
    usecase.cr                       検証、保存、再読み込み、反映
  runtime/                         実行環境
    paths.cr                         設定、ログ、vrmanifest の置き場所
    logging.cr                       日次ローテーションのログ
    icon_repository.cr               アイコンファイルの読み出しとキャッシュ
    win32.cr                         Win32 API の宣言
    tray.cr                          トレイアイコンとメニュー
    settings_window.cr               libui-ng による設定編集ウィンドウ
    history_window.cr                libui-ng による通知履歴のウィンドウ
    history_rows.cr                  履歴の 1 件を、一覧と全文の文字列へ直す
    frame_install_window.cr          libui-ng による Frame へのインストールのウィンドウ
    frame_install_texts.cr           進み具合を、そのウィンドウに出す文言へ直す
    scheduler.cr                     ポーリングと終了イベントの確認
  error/
    usecase.cr                       例外のログ記録とトレイ通知
```

Frame 版は入口が別（`src/frame_main.cr`）で、Windows 版と同じソースツリーから必要なファイルだけを require する。
`flag?(:windows)` で 1 つの入口を分岐させていないのは、Windows 版の composition root がトレイ、設定ウィンドウ、WinRT のシムに依存しており、それらを 1 つずつ条件で外すより、Frame 版に要るものだけを並べるほうが依存を追いやすいためである。
共有しているのは、通知の中継（`notify/usecase`）、睡眠時の停止（`sleep/usecase`）、XSOverlay への WebSocket 送信、外部サービスの障害検知、設定の検証、更新の確認、ログ、文言の仕組みである。

Frame 版の通知の流れは Windows 版と同じである。
通知元は `SourceRepository` を継承して `Incoming` を返し、`notify/usecase` がフィルタ、ルール解決、整形、送信の順に処理する。
Frame 版の通知元は、デスクトップの通知（`desktop_notification/`）、バッテリー（`frame_sources/`）、外部サービスの障害検知（`service_status/`）の 3 つである。
PC 版から届いた通知だけはこの流れを通らない。PC 版が整形を済ませているので、中継のサーバ（`frame_relay/server.cr`）がそのまま XSOverlay へ渡す。

設定ファイルは版ごとに形が違う（`config/models.cr` の `Config::Root` と、`frame/config.cr` の `Frame::Config`）。
ただし通知の扱いを決める項目（filter、defaults、rules、sleep のスケジュール）は、Frame 版も Windows 版の型をそのまま持つ。
中継と検証は `Config::Root` を受け取るので、Frame 版は自分の設定をその形へ写して渡す（`Frame::Config#to_root`）。
`Config::Root` をそのまま Frame 版の設定にしなかったのは、Frame 版にだけある項目（PC 版からの中継、自動更新）を持てず、Windows 版にだけある項目（SteamVR への登録の記録、システムヘルス）がファイルに出るためである。

デスクトップの通知は、D-Bus のワイヤ形式を直に扱って読む（`dbus/`）。
libdbus を使わないのは、Frame 版の実行ファイルの動的な依存を glibc だけに絞ってあるためである（`scripts/build-frame.sh`）。
使う範囲はメソッドの呼び出しと返事、シグナルの受け取りに限られる。

ダッシュボードのタブは、Frame 版と PC 版が同じ画面（`view.cr`）と同じ進め方（`usecase.cr`）を使う。
設定のページも、行の部品と、既定の通知設定とアプリ別ルールのタブを共有する（`settings_form.cr`）。版ごとのクラス（`pc_settings.cr`、`frame/dashboard_settings.cr`）は、自分の設定をこの部品の持つ値へ流し込み、保存のときに値から設定を組み立てる。
版ごとに持つものは 3 つある。

| | Frame 版 | PC 版 |
|---|---|---|
| 画面へ出す内容 | `frame_presenter.cr`（XSOverlay、通知の中継、PC 版からの中継、バッテリー） | `pc_presenter.cr`（通知の送り先、中継、システムヘルス） |
| 描画先（`Canvas` の実装） | `cairo.cr`（libcairo を実行時に読み込む） | `gdiplus.cr`（GDI+） |
| SteamVR へ出す手段 | `openvr_overlay.cr`（自分で OpenVR を初期化する） | `shared_openvr_overlay.cr`（SteamVR 連携の接続を借りる） |

画面へ出す内容は、札（見出し、状態を表す 1 行、良し悪し）の並びと、直近の通知の行の並びである。
札の中身は版ごとに違うが、画面はこの形だけを見て描くので、札を足しても画面の側は変わらない。

PC 版が接続を借りるのは、OpenVR の初期化がプロセスに 1 つだからである。
PC 版は SteamVR への登録と終了の検知のために既に初期化しており（`steamvr/openvr_repository.cr`）、タブはそこから `IVROverlay` の FnTable だけを受け取る。
終了のイベントも、接続の持ち主である SteamVR 連携だけが読む。両方が読むと、片方が取り出したイベントをもう片方は受け取れない。

PC 版は、画面を Direct3D 11 のテクスチャとして渡す（`SetOverlayTexture`）。
画素をそのまま渡す `SetOverlayRaw` は、Windows の SteamVR では渡し直すたびにタブが 1 フレームほど消える（0.2.6-test5 で、画面のちらつきとして報告された）。
PC 版の画面はメモリの使用率や GPU の温度が変わるたびに描き直すため、数秒おきに消えることになる。
テクスチャは 1 枚を作って書き換え、同じものを渡し続ける。
テクスチャを作れないときと、SteamVR が受け取らなかったときは、`SetOverlayRaw` へ戻る。
Frame 版は `SetOverlayRaw` のままである。Frame の SteamVR で同じことが起きるかは確かめていない。

Frame 版のタブには `VROverlayFlags_EnableControlBarClose` を立てる。ダッシュボードの下に並ぶアイコンへポインタを合わせると SteamVR が「閉じる」のボタンを出し、押されると `VREvent_OverlayClosed` がタブへ届く。
これを受けたら、タブを消して OpenVR を閉じ、次に SteamVR が起動するまでタブを出さない（`frame/standby.cr`）。作りは KxFrameControllerManager と同じである。
常駐のプロセスは終えない。終えると、次に Frame を起動するまで戻らないためである。ユニットはログインのときにしか起動せず、正常な終了は `Restart=on-failure` でも起動し直されない。
KxFrameControllerManager と違い、休むのはタブだけで、通知の中継は続ける。あちらの機能は OpenVR の接続を使うので接続を閉じると止まるが、こちらの中継は OpenVR を使わない。
休みに入るときは、vrserver のプロセス番号と起動時刻、それに `boot_id` を状態のファイル（`standby.json`）へ残す。休んでいる間は 1 秒ごとに見比べ、vrserver がいなくなるか別のものに替わったら、SteamVR へつなぎに行く動きへ戻る。
ファイルへ残すのは、休んでいる間に自動更新が常駐を再起動しても休みを続けるためである。`start` コマンドはこのファイルを消し、動いている常駐にタブを出し直させる。
全般のタブの「終了」と違って 2 回押しにしないのは、アイコンへポインタを合わせてから押す手順を既に踏んでいるためである。
PC 版には出さない。PC 版は SteamVR の起動と終了に合わせて始まって終わり、止めたいときはトレイから終了できるためである。

タブのアイコンは、画面と同じ `Canvas` で描いて渡す（`icon.cr`）。画像のファイルを配布物へ足さないためである。
こちらはタブを作るときに 1 回渡すだけなので、`SetOverlayRaw` を使う。
ビルドと配布は `scripts/build-frame.sh`、`scripts/verify-frame.sh`、`scripts/package-frame.sh`、`packaging/` が受け持つ。

`src/` の外に、集約サーバー（`status-server/`）がある。
`service_status` が読む配信 JSON を作って配る側で、本体とは shard もビルドもデプロイも別である。
本体との接点は配信 JSON の形だけで、互いのコードは参照しない。
構成は `status-server/README.md` にある。

## 依存の向き

依存の向きは次のとおり固定する。

- `notify` は他のどのコンテキストにも依存しない。ただし設定の型（`config/models`）だけは参照する。
- ソース実装は `SourceRepository` を継承し、`Incoming` を返す。
- シンク実装は `PostRepository` を継承し、`Message` を自分のワイヤ形式へ変換する。
- `notify/usecase` が知っているのは、`SourceRepository` の集合、ソース別の `MessageBuilder`、`PostRepository` の集合、設定スナップショットだけである。XSOverlay にも WinRT にも OpenVR にも依存しない。
- `runtime` は usecase を呼ぶだけで、ロジックを持たない。
- FFI の `lib` 宣言はコンテキスト内の `ffi.cr` に隔離し、同じコンテキストの repository だけが参照する。

この規則の目的は、テスト境界の確保と、追加のときに変更範囲を狭めることにある。
`SourceRepository` と `PostRepository` をテスト用実装に差し替えれば、フィルタも整形も fan-out も、実 XSOverlay にも実通知にも触れずに検証できる。

## 中立形式を 2 層に分ける理由

`Notify::Message` は、どのシンクでも意味を持つ**コア**（`title`、`body`、`icon`、`timeout`、`sound`、`volume`、`source_app`）と、シンクによっては解釈されない**表示ヒント**（`height`、`opacity`）に分けてある。

シンクが XSOverlay だけなら 1 層で足りる。
分けているのは、Discord webhook のようにコアしか表現できないシンクを足したときに、アダプタが「解釈できるものだけを使う」と判断できるようにするためである。
各アダプタはコアを必ず反映し、表示ヒントは自分が扱えるものだけを使う。

## 差分検出をソース側に置く理由

「前回から増えた通知」をどう見つけるかは、ソースごとに違う。
Windows の通知では `id` の集合を比べるが、ログファイルを読むソースなら追記部分を読み、イベントを購読するソースならバッファを持つ。

そのため差分検出は `SourceRepository#poll_new` の契約に含め、実装へ閉じている。
中立の usecase 側に置くと、ソースが増えるたびにソース固有の知識がそこへ積み上がる。

同じ理由で、整形（テンプレートの展開、表示時間の計算、アイコンの解決）もソース側の `MessageBuilder` に置いている。
`notify/usecase` に残るのはパイプラインの順序と fan-out だけである。

## 中継の流れ

一時停止しているか、睡眠中であれば、ポーリングだけを行い、取れた通知は破棄する。
睡眠中かは `SleepGate` に問い合わせる。notify は睡眠中の決め方を知らず、時刻や外部アプリの状態を見るのは sleep コンテキストである。

新しい通知 1 件ごとに、次の順で処理する。

1. **フィルタ判定**：`filter.mode` と `filter.apps` に従い、`app_id` の前方一致で中継の可否を決める。
2. **ルール解決**：`rules` を上から評価し、最初にマッチしたものを採用する。マッチしなければ `defaults` を使う。
3. **整形**：`title_template` を展開し、本文を `max_body_length` で切り詰める。
4. **表示時間の決定**：`fixed` なら指定の秒数、`dynamic` なら文字数から計算して `min` と `max` でクランプする。
5. **表示ヒントの決定**：本文の有無と長さから高さを決め、透明度をルールから引く。
6. **アイコンの決定**：`app`、組み込みアイコン名、ファイルパスのいずれかを解決する。
7. **fan-out**：組み立てた `Message` を有効なすべてのシンクへ渡す。

あるシンクの送信が失敗しても他のシンクへの送信は続け、失敗はシンクごとにログへ残す。
送信できなかった通知はキューに溜めず破棄する。

fan-out まで進んだ通知は、送信の結果とともに `Notify::History` へ記録する。
履歴は直近 20 件をメモリに持つだけで、ファイルへは書かない。
通知の本文はログにも残さない約束であり、履歴をファイルへ書くと同じ内容がディスクに残るためである。
記録するのは整形前の件名と本文である。整形後の本文は `max_body_length` で切り詰められており、読み直す用途に足りない。
フィルタで除外した通知、一時停止や睡眠で破棄した通知、テスト通知は記録しない。

## スレッドとファイバ

常駐の主ループは 1 本のスレッドで回る。

```
loop do
  トレイのメッセージを処理する
  libui-ng のステップを 1 回進める
  ポーリングと SteamVR のイベント確認を行う
  10 ミリ秒眠る
end
```

`GetMessage` で待たずに `PeekMessage` で読み取り、短い `sleep` を挟む。
Crystal のファイバは協調的にしか切り替わらないため、ブロックする Win32 の呼び出しで待ってしまうと、WebSocket の接続維持を担うファイバが動けなくなるからである。
`sleep` がスケジューラへ制御を返し、そこで接続の維持や再接続が進む。

この構造の結果、トレイと設定ウィンドウは同じ UI スレッドを共有する。
仕様書が未決としていた「libui-ng のメインループとトレイの共存」は、`uiMain` で待たずに `uiMainStep(0)` で 1 歩ずつ進める形で解いている。

WinRT の呼び出しだけは別である。
`IAsyncOperation` の同期待ちは STA では行えず、かといって主スレッドを MTA に固定するとトレイやシェルの操作に影響が出る。
そこでシムが内部にワーカースレッドを 1 本持ち、そこで MTA を初期化して WinRT の呼び出しを引き受ける。
本体から見ると、シムの C API はどのスレッドから呼んでも直列に処理される普通の関数である。

NVML の呼び出しも主スレッドでは行わない。
NVIDIA の GPU が応答を止めると NVML の呼び出しは戻らなくなり、主ループから呼んでいると、GPU が止まった時点でトレイも中継も止まる。
シムの `nvml_monitor` が取得用のスレッドを 1 本持ち、本体は最後に取れた値と、取れてからの経過時間を待たずに読む。
終了時は取得スレッドの終わりを 1 秒だけ待つ。NVML の中で止まっているスレッドを待ち続けると、本体が終了できなくなるためである。
`nvml.dll` はリンクせず、ドライバが入れたものを実行時にロードする。`openvr_api.dll` と同じ扱いであり、無い環境では取得元ごと使えないものとして常駐を続ける。

## 設定の反映

設定は不変のスナップショット（`Config::Root`）として持ち、反映はスナップショットの差し替えで行う。
ポーリングの 1 周期は最初にスナップショットを読み取ってから進むため、周期の途中で新旧の設定が混ざらない。

保存は全項目が検証を通ったときだけ行う。
検証は `config/usecase` にあり、`sources` と `sinks` の各セクションは、そのアダプタが登録した検証に委ねる。
アダプタを足すときは、`main.cr` で自分のセクションの検証を登録する。

## ソースを足す

1. `src/` に新しいコンテキストのディレクトリを作る。
2. `Notify::SourceRepository` を継承した repository を書く。`source_id`、`poll_new`、`poll_interval` を実装し、差分検出はこの中に閉じる。
3. `Notify::MessageBuilder` を継承した usecase を書く。`Incoming` と解決済みのルールから `Notify::Message` を組み立てる。整形が Windows 通知と同じでよければ `Notify::TemplateMessageBuilder` を継承し、`source_id` だけを返す。
4. 設定型（`enabled` と個別の項目）を models に置き、`validate` を用意する。
5. `main.cr` の `build_sources` で組み立て、`register_validators` で検証を登録する。
6. 設定ファイルの `sources` に新しいキーが増える。既存のキーは変わらない。

`notify` と既存のコンテキストには手を入れない。

## システムヘルスに計測値と規則を足す

システムヘルスは、計測値の取得と規則の評価を分けてある。
`SystemHealth::Evaluator` が受け取るのは計測値の名前と値の対だけであり、値がどこから来たかを見ない。
この分離により、継続時間や解除のしきい値や再発報の間隔は、Windows の外の単体テストで検証できる。

計測値を足すときは `SystemHealth::MetricProvider` を継承し、`main.cr` で `Repository` へ渡す並びに加える。
`sample` は主ループの中で呼ばれるため、待ちうる取得はここで行えない。
GPU の計測値のように、GPU が応答を止めると取得も戻らなくなるものは、別のスレッドで取り、`sample` では最後に取れた値を書く。
スレッドを立てる取得元は `start` と `stop` を実装する。ソースの開始と停止、`providers` の切り替えに合わせて呼ばれる。
前回の確認からの増分で値を求める取得元は、その状態を `stop` で捨てる。止めていた間の増分を、次に開始したときの値へ含めないためである。

規則の条件は 1 つの計測値としきい値で表す。
2 つの計測値を組み合わせる規則には `SecondaryCondition` を重ねる。発報には両方の条件が要り、どちらかが解除の側へ離れれば解除になる。

規則を足すときは `SystemHealth::RULES` に定義を加え、`locales` に発報と解除の文言を足す。
文言の鍵は `notify.system_health.<規則の id>.title` の形で、足し忘れは spec が検出する。
設定ウィンドウは `RULES` から規則ごとのページを作るため、画面の側に足すコードは無い。
ページの見出しと説明としきい値の名前を、`settings.health.rule.<規則の id>` などの鍵で `locales` に足す。
「現在の状態」のページに出す計測値の行は `settings.health.current.<規則の id>` に書く。
この行には `{value}`、`{threshold}`、`{clear_threshold}`、`{secondary_value}`、`{secondary_threshold}` を書ける。

## シンクを足す

1. `src/` に新しいコンテキストのディレクトリを作る。
2. `Notify::PostRepository` を継承した repository を書く。`Message` のコアを必ず反映し、表示ヒントは扱えるものだけ使う。
3. 設定型と `validate` を用意する。
4. `main.cr` の `build_sinks` で組み立て、`register_validators` で検証を登録する。

## 仕様書からの変更点

仕様書（issue #1）が未決としていた点のうち、実装で決めたものを挙げる。

- **CRT のリンク設定**：シムは静的 CRT（`/MT`）でビルドする。リンク時に `RuntimeLibrary` の食い違いを見るのは、その記録を持つオブジェクト同士である。Crystal が生成するオブジェクトはこの記録を持たない。記録を持つのは uing が配る `ui.lib` とシムだけで、`ui.lib` は静的 CRT でビルドされている。そのためシムが合わせる相手は Crystal ではなく `ui.lib` になる。本体を `--static` でビルドすると Crystal 側も静的 CRT（`libcmt.lib`）を要求するため、三者が揃う。uing がリンク行へ足す `/NODEFAULTLIB:LIBCMT` が外すのは既定ライブラリの一覧であり、Crystal が絶対パスで明示的に渡す `libcmt.lib` はその対象にならない。
- **exe を 1 ファイルにするためのリンク**：本体は `--static` でビルドする。Crystal の Windows 配布物は依存ライブラリを静的版（`lib/z.lib` など）とインポートライブラリ（`lib/z-dynamic.lib` など）の両方で持ち、コンパイラは `--static` なら `-static`、既定では `-dynamic` を付けた名前を先に探す。`-static` 版は配布物に無いため `--static` では素の名前、つまり静的版へ落ちる。付けないと `zlib1.dll` や `libcrypto-3-x64.dll` を要求する exe になる。手元では Crystal がそれらの DLL を exe の隣へ複製するので動いてしまい、exe だけを配ったときに初めて起動しない。CI はビルド後に `dumpbin /dependents` で実際の依存を見て、同梱前提の DLL が残っていれば落とす。
- **uing の静的リンク**：uing 0.2.0 は libui-ng の静的ライブラリを postinstall で取得し、そのままリンクする。fork も設定の上書きも要らなかった。
- **libui-ng とトレイの共存**：`uiMainStep(0)` を主ループから呼ぶ形で、UI スレッド 1 本に収めた。専用スレッドへの分離はしていない。
- **libui-ng の後始末**：終了時に `uiUninit` を呼ばない（issue #91）。`uiUninit` は解放されていない確保が残っていると `abort()` でプロセスを落とす。設定ウィンドウは閉じても隠すだけで破棄しないため、終了の時点では必ず確保が残る。`uiUninit` が片付けるものは、プロセスの終了とともに OS が片付ける。
- **openvr のインターフェースバージョン**：`IVRSystem_026` と `IVRApplications_008` に固定した。FnTable の並びは `openvr_capi.h` から機械的に写している。起動時に `VR_IsInterfaceVersionValid` で検証し、通らなければ SteamVR 連携を無効にして常駐を続ける。
- **OpenVR の初期化の種別**：`VRApplication_Background` で初期化する。SteamVR が動いていないときに SteamVR を起こさず、初期化のほうを失敗させる種別はこれだけである。`VRApplication_Overlay` では、設定を見たいだけの手動起動でも SteamVR が起動してしまう（issue #12）。本ツールが OpenVR に求めるのは vrmanifest の登録と自動起動の設定、`VREvent_Quit` の受け取り、そしてダッシュボードのタブである。Frame 版はタブを Background のまま作っており、PC 版も同じ種別のまま `IVROverlay_028` を使う。PC 版のタブが Background で作れることは実機では確かめていない（docs/development.md）。SteamVR が動いていないことは `VRInitError_Init_NoServerForBackgroundApp` という初期化の失敗として表れるので、この番号だけは異常として扱わず、60 秒ごとの再試行を続ける。vrmanifest に書く `is_dashboard_overlay` はこれとは別物であり、そのままにしてある。あちらは SteamVR がアプリをどう分類し、自動起動でどう扱うかを決めるもので、アプリ自身が `VR_Init` へ渡す種別とは関係しない。
- **SteamVR が動いていないときの登録**：行えないものとして扱い、操作そのものを押せなくする。OpenVR の `IVRApplications` は vrserver が動いていないと使えず、#12 で Background 初期化へ変えてから、SteamVR を起動していない手動起動が普通の状態になった。トレイのメニューは以前から `steamvr_available` で無効にしていたが、設定ウィンドウのボタンは押せたままで、押すと黙って失敗しエラー通知が出るだけだった。両方を同じ条件で無効にする。SteamVR の設定ファイル（`appconfig.json` の `manifest_paths` と `vrappconfig/<app_key>.vrappconfig` の `autolaunch`）へ直に書けば非起動時でも登録はできるが、採らない。SteamVR は設定をメモリに持ち終了時に書き戻すため、動いている間に書いても消える（[ValveSoftware/openvr#1537](https://github.com/ValveSoftware/openvr/issues/1537)）。動いていない間に限れば書けるが、`appconfig.json` には他のアプリの登録も入っており、こちらが形式を読み違えるとそれらを巻き添えにする。文書化されていない私有の設定ファイルを書く危険に対して、得られるのは「SteamVR を起動する前に登録できる」ことだけである。
- **openvrpaths.vrpath の形式差**：`runtime` 配列を一次の情報源とし、読めない場合は `%ProgramFiles(x86)%\Steam\steamapps\common\SteamVR` を試すフォールバックを足した。
- **アプリ別ルールの一覧ウィジェット**：Table と編集フォームの組み合わせにした。並べ替えに意味があるため、上下の移動ボタンを付けている。当初はドロップダウンと編集フォームの組み合わせで始めたが、一覧なのに開くまで全体が見えず、上下の移動ボタンを押しても結果がその場で見えなかったため Table へ移した（issue #36）。先勝ちマッチのため並び順そのものが設定の意味を持つのに、その並びが隠れていたことになる。列は「順 / match_app_id / 上書き」の 3 つで、どのルールが実質空なのかも一覧から分かる。Table はモデルベースであり、行数とセルの中身は `SettingsWindow` が持つルールの配列から読み、行の増減は通知で伝える。
- **アプリケーションマニフェスト**：本体からは埋め込まない。Common Controls v6 の宣言は uing が埋め込むマニフェストが持っており、同じ RT_MANIFEST リソースを重ねると衝突する。DPI awareness は起動時に `SetProcessDpiAwarenessContext` を呼んで設定する。
- **THIRD-PARTY-NOTICES の埋め込み**：`.res` ではなくコンパイル時の `read_file` で実行ファイルへ取り込む。埋め込む先が exe である点は変わらず、リソースの ID を管理せずに済む。
- **外部サービスの障害検知の取得元**：仕様書 10 章は各サービスのステータスページを本体から直接ポーリングする案だったが、集約サーバー（`status-server/`、もとは VRCServiceStatusPanel）の配信 JSON を 1 本だけ読む形にした（issue #5）。あちらが 1 分ごとに各サービスを判定済みの 4 段階で配っており、Statuspage の読み方や合成監視の判定を本体へ持ち込まずに済む。本体側に残るのは前回のレベルとの比較だけで、`poll_new` の契約にそのまま乗る。取得は別のファイバで待ち、`poll_new` は取れるまで空を返す。主ループの中で HTTP の応答を待つと、その間はトレイも設定画面も止まるためである。
- **シムのスレッド契約**：仕様書は「`nls_init` を呼んだスレッドと同じスレッドから全 API を呼ぶ」としていたが、シムが内部にワーカースレッドを持つ形に変えた。本体側はどのスレッドから呼んでもよい。

残っているのは、実機でしか確かめられない項目である。
表示の高さの係数、アイコンの見え方、同一アプリの連投を抑えるかどうかは、XSOverlay の実表示を見てから決める。
