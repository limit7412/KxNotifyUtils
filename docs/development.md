# 開発ガイド

日本語 | [English](development.en.md)

## ビルド（Windows）

必要なものは次のとおりである。

- Visual Studio 2022 以降の C++ ビルドツール（`cmake` と `rc.exe` に PATH が通っていること）
- Crystal の Windows 版（MSVC ツールチェーン）

```powershell
pwsh scripts/build.ps1
```

このスクリプトは順に、shard を取得し、シムの静的ライブラリをビルドし、リソースをコンパイルし、本体をリンクする。
出来上がるのは `KxNotifyUtils.exe` の 1 ファイルである。

CI とリリースも同じスクリプトを呼ぶ。
複合アクション（`.github/actions/build-windows`）が持つのは、MSVC と Crystal を用意すること、これを呼ぶこと、出来た exe を検査することだけである。
手順を 2 か所に書くと、片方だけ直したときに配布物と手元ビルドが食い違い、しかも手元では再現しないため気付けない（issue #20）。

バージョンを埋める場合は `-Version` を渡す。
省略すると `src/main.cr` と `res/kxnotifyutils.rc` の既定値のままになる。
渡した場合は `res/kxnotifyutils.rc` を書き換えてリソースをコンパイルし、その後で元へ戻す。
作業ツリーは汚れない。

```powershell
pwsh scripts/build.ps1 -Version 1.2.3
```

以下はスクリプトが渡している指定のうち、外すとビルドは通るのに配布先で壊れるものである。

`--static` は配布物を exe 1 ファイルにするために要る。

Crystal の Windows 配布物は、依存ライブラリを静的版（`lib/z.lib` など）とインポートライブラリ（`lib/z-dynamic.lib` など）の両方で持っている。
コンパイラは `--static` なら `-static`、既定では `-dynamic` を付けた名前を先に探す。
`-static` 版は配布物に無いため `--static` では素の名前、つまり静的版へ落ちる。

付けずにビルドすると `zlib1.dll` や `libcrypto-3-x64.dll` を要求する exe ができる。
手元では Crystal がそれらの DLL を exe の隣へ複製するので動いてしまい、exe だけを配ったときに初めて起動しなくなる。

`--no-debug` を外すと uing が libui-ng の debug 版を選ぶ。
uing はデバッグ情報の有無で libui-ng の release と debug を選び分けており、Crystal はデバッグ情報を既定で出すため、`--release` だけでは debug 版が使われる。

シムの CRT は静的（`/MT`）に固定してある。
uing が配る `ui.lib` が静的 CRT でビルドされており、そこに合わせないとリンク時に `RuntimeLibrary` の食い違いで止まる。
理由は `docs/architecture.md` の「仕様書からの変更点」に書いた。

`/SUBSYSTEM:WINDOWS` はコンソールを開かせないために要る。
付けないとコンソールの exe になり、起動のたびにコンソールウィンドウが残る（issue #19）。
トレイ常駐であり、標準出力へは何も書かないため失うものは無い。

普通ならここでエントリポイントも変えることになる。
`/SUBSYSTEM:WINDOWS` はリンカの既定エントリを `wWinMainCRTStartup` にし、`WinMain` が無いとリンクが止まるためである。
Crystal が `/ENTRY:wmainCRTStartup` を明示しているので、そちらは起きない。

コンソールが無いと標準出力と標準エラーは閉じたハンドルになる。
`src/main.cr` の末尾が起動を囲んでいるのはそのためで、漏れた例外はログファイルへ落としてから終える。

`openvr_api.dll` はリンクしない。
SteamVR がインストールしたものを実行時に探してロードする。

## バージョンとリリース

版の source of truth はタグである。
リポジトリに書かれているバージョンは手元でビルドしたときの既定値であり、リリースの版を決めるものではない。

- `src/main.cr` の `VERSION` は環境変数 `KXNOTIFYUTILS_VERSION` から読む。渡さなければ `0.1.0-dev` になる。
- `res/kxnotifyutils.rc` のバージョン情報は、ビルドの複合アクションがワークスペース上で書き換える。コミットはしない。

タグは `X.Y.Z` を安定版、`X.Y.Z-testN` をプレリリースとする。

### プレリリース（自動）

`master` へ取り込むと `.github/workflows/prerelease.yml` が動く。
最新の安定版タグからパッチを 1 つ上げた `X.Y.(Z+1)` を次期バージョンとし、`-testN` の N を進めてタグを打ち、exe を添えたプレリリースを作る。

exe の中身が変わらない変更（spec、ドキュメント、ワークフロー自身）では作らない。
判定しているパスの一覧はワークフロー内のコメントにある。

マイナーやメジャーを上げたいプレリリースは手動で作る。

### 安定版リリース（手動）

GitHub でタグ `X.Y.Z` のリリースを作って公開すると、`.github/workflows/release.yml` が exe をビルドして添付する。

プレリリースを正式リリースへ昇格した場合は、昇格前の公開時点で exe が添付済みのため何も動かない。

### 配布用の zip

リリースとプレリリースには、exe と並べて `KxNotifyUtils-<バージョン>.zip` も添付する。
BOOTH ではファイルを添えて頒布するため、そちらへはこの zip をアップロードする。

中身は `KxNotifyUtils/` フォルダの下に置いた exe、`LICENSE.txt`、`THIRD-PARTY-NOTICES.md` である。
作るのは `scripts/package.ps1` で、手元でも `pwsh scripts/package.ps1 -Version 1.2.3` で同じものを作れる。

exe 単体の添付は外さない。
更新の確認と自動更新は、リリースに添付された `KxNotifyUtils.exe` を名前で探している。

### ビルド手順の置き場所

CI とリリースとプレリリースは、いずれも `.github/actions/build-windows` の複合アクションでビルドする。
手順を分けて持つと、CI が通ったのにリリースで落ちる状態が起きるため、1 か所にまとめてある。

## テスト

### 単体テスト

```
crystal spec
```

外部境界をテスト用実装に差し替えているため、XSOverlay も SteamVR も Windows の通知も要らない。
差し替えの実装は `spec/support/fakes.cr` にある。

送信まわりだけは実際のソケットを相手にする。
`spec/xsoverlay/transport_spec.cr` はローカルに WebSocket サーバと UDP の受け口を立て、送ったものが届くこと、切断したら再接続することを確かめる。

### シムのテストハーネス

シムは静的ライブラリとして本体へ統合されるため、単体で動かすには専用の実行ファイルを使う。

```powershell
./shim/build/Release/shim_harness.exe            # 許可状態と通知一覧を表示する
./shim/build/Release/shim_harness.exe leak 10000 # 取得と解放を繰り返す
```

`leak` は解放漏れの確認に使う。
アイコンのキャッシュ分だけは増えるが、それ以外に使用量が増え続けないことを見る。

どちらの使い方でも、最初に NVML の取得を 1 回試して結果を表示する。
NVIDIA の GPU がある PC では、温度、ドライバが返した 3 つのしきい値（動作上限、減速、停止）、ファン、クロックを制限している理由が出る。
`gpu.thermal_margin` が余裕の計算に使う上限が自分の機種で何度になるかは、この出力で確かめられる。
NVIDIA の GPU が無い PC では `Unavailable` と出て、通知の確認へ進む。

## Linux で確認できること

開発の主な確認は Linux 上でも行える。

```
shards install
crystal tool format --check src spec
crystal spec
crystal build --cross-compile --target x86_64-pc-windows-msvc src/main.cr -o kx
```

最後のクロスコンパイルは、リンクを行わずに Windows 向けの意味解析だけを走らせる。
FFI の宣言、トレイ、設定ウィンドウなど、Linux では実行できないコードもここで型検査される。
実行ファイルはできないので、動作の確認には Windows が要る。

CI もこの 2 段構成を採っている。
Linux のジョブで書式と単体テストとクロスコンパイルを回し、Windows のジョブでシムを含む実際のビルドと単体テストを行う。

Frame 版は 3 つ目のジョブが arm のランナー（`ubuntu-24.04-arm`）でビルドする。
`scripts/build-frame.sh` でビルドし（shard は `shards install --skip-postinstall` で取得する）、`scripts/verify-frame.sh` で、aarch64 向けであること、動的な依存が glibc だけであること、要求する glibc が 2.39 以下であること、起動して版を表示できることを確かめる。

OpenSSL を静的に取り込むので、認証局の証明書を探す既定の場所は、ビルドした環境のもの（Ubuntu の `/usr/lib/ssl`）が実行ファイルに埋まる。
SteamOS にはこの場所が無く、そのままでは HTTPS の接続がすべて `unregistered scheme` で失敗する。
Frame 版は起動のたびに、既定の場所が無ければ `/etc/ssl/certs/ca-certificates.crt` などから証明書のファイルを探し、環境変数 `SSL_CERT_FILE` へ入れる（`src/runtime/ca_bundle.cr`）。
`SSL_CERT_FILE` か `SSL_CERT_DIR` を自分で設定してあれば、そちらを使う。
手元の x86_64 の Linux でも同じスクリプトでビルドでき、中継と `get.sh` の流れはそこで試せる。

```
scripts/build-frame.sh --output /tmp/kx-notify-utils
scripts/verify-frame.sh /tmp/kx-notify-utils
```

ダッシュボードの画面は、実機なしで PNG へ描き出して確かめられる。Linux では libcairo2 と fonts-noto-cjk が要る。

```
crystal run scripts/preview_dashboard.cr -- /tmp/dashboard
```

Frame 版と PC 版の両方の場面を、動かしている OS の描画先で描く。Linux では libcairo、Windows では GDI+ である。
画面の組み立ては同じなので、配置と文字の収まりはどちらの OS でも確かめられる。
PC 版の実際の字形と文字の幅は GDI+ でしか分からないため、Windows の CI がこのスクリプトを動かし、描いた PNG を成果物（`dashboard-preview`）に残す。
PC 版の画面は、座標の 2 倍の画素（2048×1280）で描く。等倍では、ダッシュボードで引き伸ばされた字の輪郭がにじんだためである。
書体は `locales` の `dashboard.font_family_windows` に、試す順にコンマで区切って並べる。CI のランナーに無い書体は飛ばされるので、成果物の字形が利用者の環境と同じとは限らない。

`shards install` は CI で試し直すようにしてある。
uing の postinstall が libui-ng の静的ライブラリを GitHub から取得しており、この取得は落ちることがあるためである。
落ちたとき shards は `Failed postinstall of uing on crystal run download.cr:` とだけ出して理由を残さないので、失敗の見分けがつきにくい。
`lib` を消してから取り直せば通る。

## 実機でしか確かめられないこと

次の項目は、SteamVR と XSOverlay と HMD が揃った環境でないと確認できない。

最初に確かめるべきなのは通知アクセスの許可である。
`UserNotificationListener` の許可はパッケージ ID と結びついており、パッケージ化していない exe では `RequestAccessAsync` が `Denied` を返し続けることがある。
仕様書もこの問題を前提に、失敗時は Windows の設定画面へ誘導する形にしている（実装済み）。
ただし設定画面にアプリが並ばず、利用者が手で許可することもできない可能性は残っている。
先行実装の扱いは分かれており、xsoverlay-notifier は MSIX で ID を付与し、xs-notify はパッケージ化せずに `RequestAccessAsync` の結果へ依存している。
この点は [#6](https://github.com/limit7412/KxNotifyUtils/issues/6) で追う。

- **単体 exe のまま通知アクセスが `Allowed` になること**（ここが通らないと中心機能が動かない）
- テスト通知が XSOverlay に出ること、実際の通知で件名と本文とアイコンが期待どおりであること
- XSOverlay を落として再起動したときに中継が復帰し、切断中の通知が捨てられること
- 送信経路を UDP にしたテスト通知が、PC の XSOverlay に出ること
- 送り先を Steam Frame にしたテスト通知が、Frame の XSOverlay に出ること
- Steam Frame をつないだとき、ログの `HMD:` の行が `Steam Frame: true` になること（HMD の名前のどの項目に `deckard` が入るかは確かめていない）
- Frame 版を `get.sh` で入れられること、`systemctl --user` でユニットが登録されて常駐が起動すること（手元では systemctl を差し替えて流れだけを確かめた）
- Frame 版が XSOverlay（127.0.0.1:42070）へ接続し、PC 版から中継した通知がアイコン付きで Frame の XSOverlay に出ること
- Frame 版が mDNS で名乗れること（Frame では別のプログラムが既に mDNS の 5353 番を使っている。共有できなければ名乗らずに動き、PC 版は `frame.local` へ接続する）と、PC 版がそれを見つけること
- Frame の XSOverlay を止めたとき、PC 版が中継から UDP へ切り替わること
- Frame 版の自動更新で実行ファイルが置き換わり、常駐が新しい版で起動し直すこと
- Frame 版のダッシュボードの「情報」の「更新を確認」と「今すぐ更新」。確かめていないのは次の点である
  - 常駐のユニットの中から `systemd-run --user` で別のユニットを起こせること
  - 取得した実行ファイルを `version` で試しに起動できること（手元では x86_64 のシェルスクリプトで確かめた）
  - 更新が進んでいる間、「状態」の行に段階が出ること（`/proc/<pid>/cmdline` の 2 つ目が `update` であることに拠る）
- トレイメニューの「Steam Frame にインストール…」から Frame 版が入ること。確かめていないのは次の点である
  - Frame の Devkit のサービスが `/login-name` と `/register` に sdev の実装どおり応えること
  - `ssh-keygen.exe` と `ssh.exe` を起動したときに、コンソールのウィンドウが出ないこと（起動と出力の読み取りは Windows の CI の spec で確かめている）
  - ssh から入ったセッションで `systemctl --user` が通ること
- Frame 版のバッテリーの通知が出ること。Frame の `/sys/class/power_supply` に、type が Battery で scope が Device でない項目があることを確かめていない
- Frame 版のダッシュボードのタブが SteamVR に出て、状態が変わると描き直されること。`/opt/steamvr/bin/linuxarm64/libopenvr_api.so` の場所と IVROverlay_028 は KxFrameControllerManager が実機で使っている値である
- PC 版を中継につないでいる間、Frame 版が障害検知の通知を出さず、切ると出すこと
- Frame 版がデスクトップの通知を読めること。手元では dbus-daemon を立て、通知を受け取るサービスを務める場合と、バスの監視で読む場合の両方で、通知が XSOverlay の形で送られるところまでを確かめた。確かめていないのは次の点である
  - Frame の常駐（systemd のユーザーユニット）からセッションバスへつながること。`DBUS_SESSION_BUS_ADDRESS` が渡らなければ `$XDG_RUNTIME_DIR/bus` を使う
  - SteamOS のバス（dbus-broker）が `BecomeMonitor` を受け付けること。手元で試したのは dbus-daemon である
  - ゲームモードに通知を受け取るサービスが無く、Frame 版が名前を持てること
  - デスクトップモードへ切り替えたとき、Plasma が名前を取って Frame 版が監視へ移り、Plasma の通知の表示が変わらないこと。Plasma が名前を置き換えで取りに来ない場合、Frame 版が名前を持ち続け、デスクトップの通知の表示が出なくなる。そのときは `desktop.serve` を `false` にする
  - Frame で使うアプリ（ブラウザ、Discord のクライアントなど）が、通知をこの経路で送ること。Flatpak のアプリはポータルを経由し、ポータルの実装が無ければ通知を送らない
- Frame 版のフィルタ、アプリ別ルール、睡眠時の停止、一時停止が、ダッシュボードから変えたとおりに働くこと（中継の処理は Windows 版と共通で、spec がある）
- PC 版のダッシュボードのタブが SteamVR に出て、状態が変わると描き直されること。確かめていないのは次の点である
  - `VRApplication_Background` で初期化したまま `CreateDashboardOverlay` が通ること（Frame 版は同じ種別で作っている）
  - SteamVR の終了に合わせて終了するとき、タブが残らないこと
  - GDI+ で描いた画素（PNG は Windows の CI で確かめている）が、SteamVR の中で色と向きを保って見えること
  - Direct3D 11 のテクスチャで渡した画面が SteamVR に出て、描き直してもちらつかないこと（テクスチャの読み書きは Windows の CI の spec で確かめている。`SetOverlayTexture` が受け取るかは SteamVR でしか分からない。受け取らなかったときはログに `SetOverlayTexture が失敗した` と残り、画素をそのまま渡す方法へ戻る）
  - タブの一覧にベルのアイコンが出ること
- ダッシュボードの設定のページを、レーザーで操作できること（Frame 版と PC 版の両方）。押された位置の読み取りは、SteamVR の代わりの関数を使った spec でしか確かめていない。確かめていないのは次の点である
  - ダッシュボードのタブで `SetOverlayInputMethod`（Mouse）と `SetOverlayMouseScale` が通り、`VREvent_MouseButtonUp` が `PollNextOverlayEvent` に届くこと（KxFrameControllerManager は Frame の実機で同じ手順を使っている）
  - 押した位置と反応する場所が合うこと。座標はテクスチャの左下を原点として届く前提で縦を逆にしている（openvr.h の注記による）。上下が逆に反応するなら、この前提が違う
  - PC 版で、イベントの中の座標を正しい位置から読めていること。Windows の `VREvent_t` は 4 バイト境界に詰めないので、座標を 16 バイト目から読んでいる（Frame 版は 12 バイト目）。この位置は構造体の定義から求めたもので、実機では確かめていない
  - PC 版で、オーバーレイごとのイベントを読んでも、SteamVR 連携の読む `VREvent_Quit` を取りこぼさないこと
  - Frame 版で、設定を保存したあと中継と通知元が起動し直さずに切り替わること
- ダッシュボードの設定のページで、SteamVR のキーボードから文字を打てること（Frame 版と PC 版の両方）。呼び出しと結果の読み取りは、SteamVR の代わりの関数を使った spec でしか確かめていない。確かめていないのは次の点である
  - ダッシュボードのタブから `ShowKeyboardForOverlay` が通り、キーボードが出ること。引数の並びは openvr_capi.h の `IVROverlay_028` から取った。出せなかったときはログに `ShowKeyboardForOverlay が失敗した` と残る
  - 完了を押したときに `VREvent_KeyboardDone`（1202）がオーバーレイごとのイベントに届き、`GetKeyboardText` で打った文字を読めること。フラグは付けていない（`KeyboardFlag_Minimal` を付けると 1 字ずつのイベントになり、SteamVR が文字を溜めない）
  - 日本語を打てるか。打てる字は SteamVR のキーボードの配列に依る
  - 改行を打てる欄（フィルタの対象の app_id）で、改行が入ること
  - Frame の SteamVR でも同じ手順でキーボードが出ること
- ダッシュボードの権利表記の欄（PC 版の情報のタブ）を、スティックやタッチパッドで送れること。欄の右端のボタンで送る操作は、レーザーで押す操作と同じ手順なので、これに依らず使える。確かめていないのは次の点である
  - `SetOverlayFlag` で `VROverlayFlags_SendVRDiscreteScrollEvents`（1 << 6）を立てると、`VREvent_ScrollDiscrete`（305）がオーバーレイごとのイベントに届くこと。値は openvr_capi.h から取った
  - 送る向き。`VREvent_Scroll_t` の ydelta が正のときに上（前）へ送ると読んでいる。逆なら、スティックを倒した向きと逆に動く
  - 1 刻みで動かす行数（3 行）が、送りすぎや送り足りなさにならないこと
  - フラグを立てたことで、ダッシュボードのほかの操作（レーザーで押す、キーボード）が変わらないこと
- ダッシュボードの権利表記の欄（PC 版の情報のタブ）を、トリガーで掴んで送れること。欄の文の上でトリガーを引き、引いたままレーザーを上下へ動かすと、動かした行数だけ欄が送られる。掴んで送る量の計算は、SteamVR の代わりの関数を使った spec でしか確かめていない。確かめていないのは次の点である
  - トリガーを引いたときに `VREvent_MouseButtonDown`（301）が、引いたまま動かしている間に `VREvent_MouseMove`（300）が、オーバーレイごとのイベントに届くこと。値は openvr_capi.h から取った
  - 送る向き。レーザーを上へ動かすと文も上へ動き、先の行が出る。スマートフォンの画面を指で送るのと同じ向きにしてある
  - レーザーの揺れで、欄が意図せず 1 行ずつ行き来しないこと。掴んだ位置から半行ぶん動くと 1 行送る
  - レーザーがタブの外へ出たときに `VREvent_MouseLeave`（304）が届き、欄を手放すこと。届かなければ、トリガーを離して戻ってきたあとも、次に引くまで欄が動き続ける
  - 欄を掴んで離したときに、離した位置のボタンが押されないこと
- 権利表記の欄の文を掴み、動かしながらトリガーを離すと、欄が惰性で動き続けて止まること。惰性の計算は spec でしか確かめていない。確かめていないのは次の点である
  - 離したときの速さの測り方。離す直前の 120 ミリ秒に動いた距離から求めている。トリガーを離す指の動きでレーザーが跳ね、意図しない向きへ欄が動かないこと
  - 惰性の強さ。離したあとに進む行数は、離したときの速さ（行/秒）に 0.35 を掛けた値である。送りすぎや送り足りなさにならないこと
  - 惰性で動いている間の見え方。欄は行の単位で動くので、遅くなるにつれて 1 行ずつ間を置いて動く
  - 惰性で動いている間にトリガーを引くと、その場で止まること
- 権利表記の欄のつまみを、トリガーで掴んで動かせること。掴める幅は、右端の送るボタンと同じ列の幅である。つまみの無いところで引くと、つまみの中央がそこへ移る。つまみは離した位置で止まり、惰性は付かない。確かめていないのは次の点である
  - 細いつまみを、レーザーで無理なく掴めること
  - つまみを動かしている間の描き直しで、画面がちらつかないこと
- SteamVR の起動で自動起動し、終了で一緒に終了すること
- **SteamVR を起動していない状態で手動起動したとき、SteamVR が起動しないこと**（issue #12）
- SteamVR より先に手動起動した場合でも、60 秒の再試行で登録と終了の連動が働くこと
- Background で初期化しても `IVRApplications` の呼び出しと `VREvent_Quit` の受け取りが通ること
- 実行ファイルを移動したときに vrmanifest が作り直され、次回の SteamVR 起動で新しいパスから起動すること
- 設定ウィンドウとトレイが同時に動くこと、メニューの操作中もポーリングが止まらないこと
- 通知履歴のウィンドウを開いたまま通知を受けたとき、一覧に行が増え、選んでいた通知の選択と全文が保たれること
- Explorer を再起動したあと、トレイアイコンが登録し直されること
- 表示の高さの係数とアイコンの見え方
- NVIDIA の GPU がある PC で、ログに NVML のしきい値が出て、GPU の温度の規則が発報すること（しきい値を緩めて確かめる）

高さの係数は `Notify::TemplateMessageBuilder` の `HEIGHT_PER_CHAR` などにある。
実表示を見て調整する前提の仮の値である。

## 集約サーバー

`status-server/` は本体と別の検査とデプロイを持つ。
リポジトリ直下の `crystal spec` と書式の検査は対象にしないので、触ったときは `status-server/README.md` の「手元で検査する」を回す。
集約サーバーの変更を exe から確かめるときは、プレリリースか手元のビルドの設定ウィンドウで、取得先を dev に切り替える（`docs/configuration.md` の `sources.service_status`）。
CI では `status-server-backend-ci.yml` と `status-server-infra-ci.yml` が、`status-server/` に触れた変更に対してだけ動く。
`master` へ入ると `prod` へ出る。`dev` へは、マージの前にブランチを指定して手で出す。流れは `status-server/docs/release.md` にある。

## アイコンを作り直す

トレイと実行ファイルのアイコンは生成物をリポジトリに含めている。
作り直す場合は次を実行する。

```
python3 tools/generate_icon.py
```

`res/kxnotifyutils.ico` と `res/kxnotifyutils-test.ico` の 2 つができる。
後者は地と印の色を入れ替えたもので、版の名前に `-test` が付くプレリリースに埋める。
どちらを埋めるかは `scripts/build.ps1` が `-Version` の値から決める。
ダッシュボードのタブのアイコンは実行時に描くので、形を変えるときは `src/dashboard/icon.cr` の数値も合わせる。

外部ライブラリを使わずに PNG を組み立て、PNG 形式のエントリを持つ ICO として書き出す。
