require "log"
require "./models"
require "./repository"

module FrameInstall
  # Frame 版を PC から入れる手順と、消す手順。
  #
  # 画面は持たない。進み具合は出来事としてブロックへ渡し、結末を返す。
  # 設定への保存も持たない。Save の段階は、結末を受けた composition root が行う。
  class Usecase
    Log = ::Log.for("frame_install")

    # ホスト名か IP アドレス。ssh の引数へ入るため、先頭の - と空白を通さない。
    HOST_PATTERN = /\A[A-Za-z0-9][A-Za-z0-9.\-]{0,252}\z/
    # Devkit のサービスが返すログイン名。ssh の引数へ入るため、形を確かめる。
    USER_PATTERN = /\A[a-z_][a-z0-9_\-]{0,31}\z/

    def initialize(@devkit : Devkit, @shell : RemoteShell, @version : String)
    end

    # Frame 版を入れる。
    #
    # token は PC 版の設定に既にあるトークンで、空なら新しく作る。
    # 既にあるものを使い回すのは、Frame 版を入れ直しても PC 版の設定を書き換えずに済ませるためである。
    def install(host : String, token : String, & : Event ->) : Installed | Failed
      token = FrameRelay::Token.generate unless FrameRelay::Token.valid?(token)

      user = connect(host) { |event| yield event }
      return user if user.is_a?(Failed)

      yield Started.new(Step::Install)
      status = @shell.run(host, user, Script.install(@version, token)) { |line| yield Output.new(line) }
      unless status == 0
        Log.warn { "Frame 版のインストールが終了コード #{status} で終わった" }
        return Failed.new(Step::Install, failure_of(status, Failure::InstallFailed))
      end
      yield Finished.new(Step::Install)

      Installed.new(token, host)
    end

    # Frame 版を止めて消す。Frame の設定ファイルとログ、Devkit の鍵の登録は残す。
    #
    # 鍵の登録を残すのは、鍵が SteamOS Devkit Client と共用だからである。
    # 消すと、利用者がそちらで行ったペアリングまで外れる。
    def uninstall(host : String, & : Event ->) : Failed?
      user = connect(host) { |event| yield event }
      return user if user.is_a?(Failed)

      yield Started.new(Step::Install)
      status = @shell.run(host, user, Script.uninstall) { |line| yield Output.new(line) }
      return Failed.new(Step::Install, failure_of(status, Failure::UninstallFailed)) unless status == 0
      yield Finished.new(Step::Install)
      nil
    end

    # Frame を見つけ、ssh で入れる状態にする。入れたらログイン名を返す。
    private def connect(host : String, & : Event ->) : String | Failed
      yield Started.new(Step::Find)
      return Failed.new(Step::Find, Failure::InvalidHost) unless HOST_PATTERN.matches?(host)
      return Failed.new(Step::Find, Failure::NoSshClient) unless @shell.available?

      user = @devkit.login_name(host)
      unless user && USER_PATTERN.matches?(user)
        Log.warn { "Devkit のサービスからログイン名を得られなかった: #{user.inspect}" }
        return Failed.new(Step::Find, Failure::NoDevkitService)
      end
      yield Finished.new(Step::Find)

      yield Started.new(Step::Pair)
      failure = pair(host, user)
      return Failed.new(Step::Pair, failure) if failure
      yield Finished.new(Step::Pair)

      user
    end

    # 鍵で入れるかを先に試し、入れなければ登録を頼む。
    #
    # 先に試すのは、登録の要求が Frame に承認の画面を出すことがあるためである。
    # 既にペアリングしてある利用者に、入れ直すたびに承認を求めない。
    private def pair(host : String, user : String) : Failure?
      key = @shell.public_key
      return Failure::KeyUnavailable unless key
      return nil if reachable?(host, user)

      Log.info { "Frame へ鍵の登録を頼む。ヘッドセットでの承認を待つ" }
      return Failure::PairingRefused unless @devkit.register(host, key)
      return Failure::SshUnavailable unless reachable?(host, user)

      nil
    end

    private def reachable?(host : String, user : String) : Bool
      @shell.run(host, user, "true") { }.zero?
    end

    private def failure_of(status : Int32, otherwise : Failure) : Failure
      status == RemoteShell::CONNECTION_FAILED ? Failure::SshUnavailable : otherwise
    end
  end
end
