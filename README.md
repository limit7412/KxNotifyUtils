<img src="docs/images/logo.svg" alt="KxNotifyUtils のロゴ" width="96" height="96">

# KxNotifyUtils

日本語 | [English](README.en.md)

KxNotifyUtils は、監視対象（**ソース**）から通知を集め、通知先（**シンク**）へ中継する Windows 常駐アプリケーションである。

ソースは Windows のデスクトップ通知と外部サービスの障害情報と PC の計測値、シンクは XSOverlay の Notification API であり、
VR セッション中でも Discord やメールなどのデスクトップ通知を HMD 内で確認できるようにする。

配布物は `KxNotifyUtils.exe` の 1 ファイルである。
DLL の同梱も zip の展開も要らず、exe を任意の場所に置けば動く。
設定とログと生成した vrmanifest は `%APPDATA%\KxNotifyUtils\` に書く。

Steam Frame の中で常駐する Frame 版（`kx-notify-utils`）もある。
入れ方は [Steam Frame で使う](#steam-frame-で使う) にまとめた。

## できること

- Windows の通知を取得して XSOverlay へ中継する
- VRChat、YouTube、Steam などの障害を検知し、状態が変わったときに通知する（β版、既定では無効）
- PC の計測値を監視し、メモリの不足や GPU の温度のような不調の前兆を通知する（β版、既定では無効）
- アプリごとにアイコン、表示時間、通知音、音量、透明度、テキストの整形を変える
- 寝ている間は通知を中継しない（時間帯の指定、トレイからのおやすみモード、OyasumiVR の睡眠モードとの連携）
- SteamVR の起動に合わせて自動起動し、SteamVR の終了に合わせて終了する
- トレイから一時停止、テスト通知、設定の編集を行う
- 直近に中継した通知を履歴のウィンドウで読み直す
- SteamVR のダッシュボードにタブを出し、通知の送り先と直近の通知を VR の中で確かめる（既定は無効、設定で有効にする）

## 動作要件

- Windows 10 バージョン 1703 以降（実運用ターゲットは Windows 11）
- XSOverlay build 667 以降
- SteamVR（SteamVR 連携を使わない場合は無くても常駐できる）
- OyasumiVR 1.11.0 以降（OyasumiVR の睡眠モードと連携する場合のみ）

## 使い方

1. [Releases](https://github.com/limit7412/KxNotifyUtils/releases) から `KxNotifyUtils.exe` を取得し、好きな場所に置く。
2. exe を実行する。タスクトレイにアイコンが出る。
3. Windows の設定でこのアプリに通知へのアクセスを許可する（初回起動時に設定画面へ誘導する）。
4. トレイメニューの「テスト通知を送信」で XSOverlay に通知が出れば準備は終わりである。

初回起動時に SteamVR の自動起動へ登録する。
登録と解除はトレイメニューと設定ウィンドウの SteamVR タブから切り替えられる。

詳しい手順は [セットアップガイド](docs/setup.md) を参照する。
設定項目の一覧は [設定リファレンス](docs/configuration.md) にある。

## Steam Frame で使う

Frame 版は、Steam Frame（aarch64 の SteamOS）の中で常駐する別の実行ファイルで、名前は `kx-notify-utils` である。
PC の Windows 版から届いた通知を Frame の XSOverlay へ中継するほか、PC をつながずに Frame だけで使うときにも、Frame で動くアプリの通知とバッテリーの残量と外部サービスの障害を XSOverlay へ出す。

入れ方は 2 つあり、どちらでも同じものが入る。
PC の Windows 版と組み合わせて使うなら、共有トークンの受け渡しまで済む「PC 版から入れる」が手間が少ない。
Frame だけで使うなら「Frame の端末で入れる」を使う。

### PC 版から入れる

Frame の端末を開かずに、PC 版の画面から入れる。PC と Frame は同じ LAN につないでおく。

1. Frame の設定で開発者モードを有効にする（Settings > System > Developer Mode）。
2. 初回は、Frame の Settings > Developer > Pair new host を開き、ペアリングを始めておく。
3. PC 版のトレイメニューにある「Steam Frame にインストール…」を開き、「インストール」を押す。同じウィンドウは、設定ウィンドウの通知先タブにあるボタンからも開ける。
4. 初回は、ヘッドセットに出るペアリングの確認を承認する。

ウィンドウに並ぶ 4 つの段階がすべて「完了」になれば終わりである。
共有トークンは PC 版が作って Frame 版へ渡し、自分の設定にも保存するので、手で写す必要は無い。

PC には OpenSSH クライアント（`ssh` と `ssh-keygen`）が要る。Windows 10 以降には標準で入っている。
この方法は Frame のホスト鍵を確かめないので、信頼できない LAN では次の「Frame の端末で入れる」を使う。

### Frame の端末で入れる

Frame のデスクトップモードで Konsole を開くか、ssh で Frame へ入り、次の 1 行を実行する。

```
curl -fsSL https://raw.githubusercontent.com/limit7412/KxNotifyUtils/master/packaging/get.sh | bash
```

`get.sh` は GitHub Releases から最も新しい正式リリースを取り、実行ファイルを `~/.local/bin/kx-notify-utils` へ置いて、systemd のユーザーユニットを登録して起動する。
sudo は使わず、ホームの外へは何も書かない。
既に入っていれば置き換えて起動し直すので、更新にもそのまま使える。

終わると共有トークンが表示される。
PC 版と組み合わせて使う場合は、PC 版の設定ウィンドウを開き、通知先タブの「Frame 版の共有トークン」にこの値を入れて保存する。
Frame だけで使う場合、トークンを写す作業は要らない。

版やトークンを指定するときは、`bash` の後ろへ `-s --` を挟んでオプションを渡す。

```
... | bash -s -- --prerelease         プレリリースも含めて最も新しい版を入れる
... | bash -s -- --version 0.3.0      版を指定して入れる
... | bash -s -- --token <トークン>   共有トークンを指定して入れる
```

入ったかどうかは `~/.local/bin/kx-notify-utils status` で確かめられる。
コマンドの一覧、ダッシュボード、更新、消し方は [Frame 版](docs/frame.md) にある。

## 既知の制約

1. **通知アクセスの許可が要る。**
   Windows の設定 > プライバシーとセキュリティ > 通知 で、このアプリに通知へのアクセスを許可する必要がある。
   パッケージ化されていないアプリではアプリ内からの許可要求が失敗することがあり、その場合は設定画面から手動で許可する。

2. **通知センターに入らない通知は中継できない。**
   応答不可モード（フォーカスアシスト）やアプリ側の通知設定によって抑制された通知は取得できないことがある。
   VR ゲームがフルスクリーン最適化で通知を抑制する場合が典型で、確実に中継したいアプリは応答不可モードの優先リストに入れておくとよい。

3. **別のマシンの XSOverlay へ送れるのは、Steam Frame の中で動く XSOverlay だけである。**
   Frame の XSOverlay は LAN からの UDP を受け付けるので、PC で出た通知を Frame へ送れる。
   PC の XSOverlay は自分のマシンからの接続しか受け付けず、別の PC で出た通知を中継する構成は組めない。
   UDP で送る通知には届いたかどうかの確認が無く、アプリのアイコンは既定のアイコンに変わる。
   Frame に Frame 版を入れると、この 2 つの制約は外れる（[Steam Frame で使う](#steam-frame-で使う)）。

4. **表示スタイルの大枠は XSOverlay 側の設定に従う。**
   本ツールが決められるのはアイコン、表示時間、高さ、透明度、通知音、テキストの内容である。
   通知の配置やフォントは XSOverlay の管轄になる。

5. **実行ファイルの移動には自動で追従するが、SteamVR の再起動が要ることがある。**
   exe を移動すると次回の起動時に vrmanifest を作り直して登録し直す。
   SteamVR の起動中に移動した場合、SteamVR 側が新しいパスを認識するのは再登録の後になるため、自動起動が一度失敗することがある。

## ビルド

Windows で次を実行する。

```powershell
pwsh scripts/build.ps1
```

必要なものは Visual Studio 2022 以降の C++ ビルドツール（`cmake` と `rc.exe`）と、Crystal の Windows 版（MSVC ツールチェーン）である。
手順の詳細と、Linux でどこまで検証できるかは [開発ガイド](docs/development.md) にまとめてある。

## 集約サーバー

外部サービスの障害情報は、各サービスのステータスページを本体が直接読むのではなく、集約サーバーが配る JSON から読む。
その集約サーバーと配信経路の定義は `status-server/` にある。
本体とは別にビルドとデプロイを行うもので、exe には入らない。
構成は [status-server/README.md](status-server/README.md) を参照する。

## ライセンス

本体は MIT License で配布する。
依存するソフトウェアのライセンス表記は [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md) にあり、同じ内容を実行ファイルへ埋め込んで設定ウィンドウの情報タブから読めるようにしている。
