require "../frame_relay/models"

# PC 版から Steam Frame へ Frame 版を入れる。
#
# Frame の開発者モードが持つ Devkit のペアリングを使う。
# PC の公開鍵を Frame へ登録してもらい、その鍵で ssh から packaging/get.sh を流す。
# 利用者が Frame の端末でコマンドを打たずに済ませるための経路であり、
# 入るものは get.sh を手で流したときと同じである。
module FrameInstall
  # Frame の Devkit のサービスが待ち受けるポート。
  DEVKIT_PORT = 32000
  SSH_PORT    =    22

  # 登録の要求で公開鍵の後ろへ付ける決まった文字列。
  # Devkit のサービスは、これが付いていない要求を登録として扱わない。
  # 値は SteamOS Devkit Client と、それと互換の sdev が送っているものである。
  MAGIC_PHRASE = "900b919520e4cf601998a71eec318fec"

  GET_URL = "https://raw.githubusercontent.com/limit7412/KxNotifyUtils/master/packaging/get.sh"

  # Frame 版の実行ファイルが入る場所。packaging/install.sh が決めている。
  REMOTE_EXECUTABLE = "~/.local/bin/kx-notify-utils"

  # 画面に出す 4 つの段階。
  enum Step
    # Frame の Devkit のサービスを見つけ、ログイン名を得る。
    Find
    # PC の鍵を Frame へ登録する。初回はヘッドセットでの承認を待つ。
    Pair
    # ssh で get.sh を流す。
    Install
    # 共有トークンを PC 版の設定へ保存する。
    Save
  end

  enum Failure
    # ホスト名が使えない形をしている。
    InvalidHost
    # Devkit のサービスに届かない。開発者モードが無効か、スリープ中か、別の LAN にいる。
    NoDevkitService
    # ssh か ssh-keygen が PC に無い。
    NoSshClient
    # 鍵を作れなかった。
    KeyUnavailable
    # 登録を断られたか、承認を待つうちに時間が切れた。
    PairingRefused
    # 登録は通ったのに ssh で入れない。
    SshUnavailable
    # get.sh が失敗した。
    InstallFailed
    # Frame 版を消す操作が失敗した。
    UninstallFailed
    # 入れ終えたが、共有トークンを PC 版の設定ファイルへ書けなかった。
    SaveFailed
    # 想定していない例外で止まった。
    Unexpected
  end

  # 進み具合を画面へ伝える出来事。
  abstract struct Event
  end

  # 段階に入った。
  record Started < Event, step : Step
  # 段階を終えた。
  record Finished < Event, step : Step
  # Frame 側の出力の 1 行。
  record Output < Event, line : String

  # 入れ終えた結果。token は Frame 版へ渡したもので、呼び出し側が PC 版の設定へ保存する。
  record Installed, token : String, host : String
  record Failed, step : Step, failure : Failure

  # Frame で流すコマンドを組み立てる。
  #
  # 値はどれも、引用符が要らない文字だけでできていることを確かめてから埋める。
  # コマンドは ssh が Frame のシェルへ 1 本の文字列として渡すため、
  # 引用符に頼ると PC 側（Windows のコマンドライン）と Frame 側（bash）の二重の解釈を通ることになる。
  module Script
    # packaging/get.sh と scripts/package-frame.sh が版に通す文字と同じ。
    VERSION_PATTERN = /\A[0-9A-Za-z.+\-]+\z/
    # ソースの既定値のままビルドしたもの。対応するリリースが無い。
    DEVELOPMENT_SUFFIX = "-dev"

    # ssh から入ったセッションでも systemctl --user が使えるようにする。
    # 対話でないセッションでは XDG_RUNTIME_DIR が入らないことがあり、
    # 無いと systemctl --user はユーザーのマネージャーへつながらない。
    ENVIRONMENT = "export XDG_RUNTIME_DIR=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"

    # get.sh を取って流すコマンド。
    #
    # PC 版と同じ版を入れる。中継の決まりが版によって変わっても、両側がそろう。
    # 開発ビルドには対応するリリースが無いため、プレリリースも含めて最も新しい版を入れる。
    #
    # pipefail を付ける。付けないと curl が失敗しても bash が空の入力を成功で終え、
    # 何も入っていないのに入れ終えたことになる。
    def self.install(version : String, token : String) : String
      raise ArgumentError.new("共有トークンの形が正しくない") unless FrameRelay::Token.valid?(token)

      selector = release?(version) ? "--version #{version}" : "--prerelease"
      "#{ENVIRONMENT}; set -o pipefail; curl -fsSL #{GET_URL} | bash -s -- #{selector} --token #{token}"
    end

    # Frame 版を止めて消すコマンド。設定ファイルとログは残す。
    def self.uninstall : String
      "#{ENVIRONMENT}; if [ -x #{REMOTE_EXECUTABLE} ]; then #{REMOTE_EXECUTABLE} uninstall && rm -f #{REMOTE_EXECUTABLE}; fi"
    end

    # 利用者が Frame の端末へ自分で貼るための 1 行。PC から入れられなかったときに見せる。
    def self.one_liner(token : String) : String
      return "curl -fsSL #{GET_URL} | bash" unless FrameRelay::Token.valid?(token)

      "curl -fsSL #{GET_URL} | bash -s -- --token #{token}"
    end

    def self.release?(version : String) : Bool
      VERSION_PATTERN.matches?(version) && !version.ends_with?(DEVELOPMENT_SUFFIX)
    end
  end
end
