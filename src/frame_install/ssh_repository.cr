require "log"
require "./command_runner"
require "./repository"

module FrameInstall
  # PC に入っている OpenSSH のクライアント（ssh、ssh-keygen）で Frame へ入る実装。
  #
  # Windows 10 以降は OpenSSH のクライアントを標準で持つ。ssh を自前で実装しないのはそのためである。
  #
  # 鍵は SteamOS Devkit Client が作る場所のものを使い、無ければ同じ場所へ同じ形式で作る。
  # 公式のクライアントや sdev でペアリングを済ませた利用者は、承認をやり直さずに済む。
  class OpenSsh < RemoteShell
    Log = ::Log.for("frame_install")

    KEY_NAME = "devkit_rsa"
    KEY_BITS = 2048
    # 接続を待つ長さ。Frame がスリープしていると応答が無く、既定のままでは数十秒待つ。
    CONNECT_TIMEOUT_SECONDS = 10

    def initialize(
      @runner : CommandRunner = CommandRunner.default,
      @key_path : String = OpenSsh.default_key_path,
      @port : Int32 = SSH_PORT,
      @ssh : String = "ssh",
      @keygen : String = "ssh-keygen",
    )
    end

    # SteamOS Devkit Client が鍵を置く場所。
    def self.default_key_path(env = ENV) : String
      {% if flag?(:windows) %}
        if local = env["LOCALAPPDATA"]?.presence
          return File.join(local, "steamos-devkit", "steamos-devkit", KEY_NAME)
        end
      {% end %}
      base = env["XDG_CONFIG_HOME"]?.presence || File.join(env["HOME"]?.presence || Path.home.to_s, ".config")
      File.join(base, "steamos-devkit", KEY_NAME)
    end

    def available? : Bool
      !Process.find_executable(@ssh).nil? && !Process.find_executable(@keygen).nil?
    end

    def public_key : String?
      public_path = "#{@key_path}.pub"
      create_key unless File.exists?(@key_path) && File.exists?(public_path)
      return nil unless File.exists?(public_path)

      File.read(public_path).strip.presence
    rescue exception : IO::Error
      Log.warn { "鍵を用意できなかった（#{@key_path}）: #{exception.message}" }
      nil
    end

    def run(host : String, user : String, command : String, & : String ->) : Int32
      @runner.run(@ssh, arguments(host, user, command)) { |line| yield line }
    end

    # ssh へ渡す引数。
    def arguments(host : String, user : String, command : String) : Array(String)
      [
        "-i", @key_path,
        "-p", @port.to_s,
        # 標準入力を読ませない。渡していないため、読もうとすると止まる。
        "-n",
        # パスワードや確認を尋ねさせない。答える相手がおらず、尋ねた時点で止まる。
        "-o", "BatchMode=yes",
        # エージェントや既定の鍵を試させない。試した数だけ認証の失敗が増え、Frame の側で打ち切られる。
        "-o", "IdentitiesOnly=yes",
        # ホスト鍵は確かめず、覚えもしない。Frame のホスト鍵は初期化で変わり、IP アドレスは
        # ルーターの割り当てで変わる。覚えると、次に別の機器が同じアドレスを得たときに接続を断られる。
        # 公式のクライアントも確かめていない。
        "-o", "StrictHostKeyChecking=no",
        "-o", "UserKnownHostsFile=#{null_device}",
        "-o", "LogLevel=ERROR",
        "-o", "ConnectTimeout=#{CONNECT_TIMEOUT_SECONDS}",
        "#{user}@#{host}",
        command,
      ]
    end

    private def create_key : Nil
      Dir.mkdir_p(File.dirname(@key_path))
      # 片方だけ残っていると ssh-keygen は上書きの確認を尋ねて止まる。
      File.delete?(@key_path)
      File.delete?("#{@key_path}.pub")

      status = @runner.run(@keygen, [
        "-q", "-t", "rsa", "-b", KEY_BITS.to_s,
        # パスフレーズは付けない。尋ねられても答える相手がいない。
        "-N", "",
        "-C", "KxNotifyUtils",
        "-f", @key_path,
      ]) { |line| Log.info { "ssh-keygen: #{line}" } }
      Log.warn { "ssh-keygen が終了コード #{status} で終わった" } unless status == 0
    end

    private def null_device : String
      {% if flag?(:windows) %}
        "NUL"
      {% else %}
        "/dev/null"
      {% end %}
    end
  end
end
