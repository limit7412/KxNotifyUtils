require "log"
require "./paths"

module Frame
  # systemd のユーザーユニットの書き出しと systemctl --user の呼び出し。
  #
  # linger は有効にしない。ログアウト中も動かす必要は無い。
  module Systemd
    Log = ::Log.for("systemd")

    UNIT_NAME         = "kx-notify-utils.service"
    UPDATE_UNIT_NAME  = "kx-notify-utils-update.service"
    UPDATE_TIMER_NAME = "kx-notify-utils-update.timer"
    # 設定画面の「今すぐ更新」が systemd-run で起こす、その場かぎりのユニット。
    MANUAL_UPDATE_UNIT_NAME = "kx-notify-utils-manual-update"

    # 雛形はコンパイル時に埋め込む。配布物の実行ファイルは単体でも install できるようにする。
    TEMPLATE              = {{ read_file("#{__DIR__}/../../packaging/kx-notify-utils.service") }}
    UPDATE_UNIT_TEMPLATE  = {{ read_file("#{__DIR__}/../../packaging/kx-notify-utils-update.service") }}
    UPDATE_TIMER_TEMPLATE = {{ read_file("#{__DIR__}/../../packaging/kx-notify-utils-update.timer") }}

    # 実行ファイルのパスを埋めたユニットの中身。
    #
    # systemd はユニットの中の % を指定子として読むため、パスの % は %% にする。
    # 引用符と改行と逆斜線は ExecStart の書式を壊すため、そういうパスは受け付けない。
    def self.unit(executable : String, template : String = TEMPLATE) : String
      if executable.includes?('"') || executable.includes?('\n') || executable.includes?('\\')
        raise ArgumentError.new("ユニットに書けない文字が実行ファイルのパスに含まれている: #{executable}")
      end
      template.gsub("@EXECUTABLE@", executable.gsub("%", "%%"))
    end

    # 書き出すユニットの名前と中身。
    def self.units(executable : String) : Hash(String, String)
      {
        UNIT_NAME         => unit(executable),
        UPDATE_UNIT_NAME  => unit(executable, UPDATE_UNIT_TEMPLATE),
        UPDATE_TIMER_NAME => UPDATE_TIMER_TEMPLATE,
      }
    end

    # systemctl --user の呼び出し。spec では差し替えて呼び出しを記録する。
    class Systemctl
      # 呼び出しが成功したら true を返す。出力はそのまま利用者へ見せる。
      #
      # quiet が真なら出力を捨てる。失敗しても構わない呼び出し（reset-failed）の警告を見せないために使う。
      def run(arguments : Array(String), quiet : Bool = false) : Bool
        redirect = quiet ? Process::Redirect::Close : Process::Redirect::Inherit
        Process.run("systemctl", ["--user"] + arguments, output: redirect, error: redirect).success?
      rescue exception : File::NotFoundError | IO::Error
        Log.error { "systemctl を呼べなかった: #{exception.message}" }
        false
      end

      # 常駐のユニットが動いているか。出力は見せない。
      def active? : Bool
        Process.run("systemctl", ["--user", "is-active", "--quiet", UNIT_NAME]).success?
      rescue File::NotFoundError | IO::Error
        false
      end
    end

    # 設定画面の「今すぐ更新」を、systemd-run へ渡す引数にする。
    #
    # --collect は、失敗して終わったユニットも片付けさせる。残ると、同じ名前で次を起こせない。
    def self.manual_update_arguments(executable : String) : Array(String)
      ["--user", "--unit=#{MANUAL_UPDATE_UNIT_NAME}", "--collect", "--quiet", executable, "update"]
    end

    # 設定画面の「今すぐ更新」を始める。始められたら true を返す。終わりは待たない。
    #
    # 常駐の中では更新しない。更新は常駐を起動し直すため、常駐の子として走らせると、
    # ユニットが止まるときに置き換えの途中で一緒に止められる。systemd-run で別のユニットにする。
    # 同じ名前のユニットが走っていれば systemd-run は断るので、重ねて押しても 2 つは走らない。
    # 手で打った `update` と同じで、設定の「自動で更新する」は見ない。
    def self.start_manual_update(executable : String) : Bool
      status = Process.run(
        "systemd-run", manual_update_arguments(executable),
        output: Process::Redirect::Close, error: Process::Redirect::Close)
      Log.error { "今すぐの更新を始められなかった（systemd-run の終了コード #{status.exit_code}）" } unless status.success?
      status.success?
    rescue exception : File::NotFoundError | IO::Error
      Log.error { "systemd-run を呼べなかった: #{exception.message}" }
      false
    end

    # 常駐のユニットが書き出されているか。
    def self.installed?(directory : String = Paths.systemd_directory) : Bool
      File.exists?(File.join(directory, UNIT_NAME))
    end

    # 自動起動が有効か。`systemctl --user enable` が置くリンクがあるかで見る。
    #
    # systemctl is-enabled を呼ばずにリンクを見るのは、設定画面が状態を描くたびに読み直すためである。
    # そのたびにプロセスを起こすのは重い。ユニットの WantedBy は default.target なので、リンクはその .wants に置かれる。
    def self.autostart_enabled?(directory : String = Paths.systemd_directory) : Bool
      link = File.join(directory, "default.target.wants", UNIT_NAME)
      !File.info?(link, follow_symlinks: false).nil?
    end

    # 自動起動を切り替える。enable と disable はユニットの起動と停止をしないので、今の常駐はそのまま動き続ける。
    #
    # 自動更新のタイマーは切り替えない。タイマーから起きた更新は、常駐が動いていなければ置き換えるだけで起動しない。
    # 自動起動を切っても、更新が常駐を勝手に起こすことは無い。
    def self.set_autostart(enabled : Bool, systemctl : Systemctl = Systemctl.new) : Bool
      systemctl.run([enabled ? "enable" : "disable", "--quiet", UNIT_NAME])
    end

    # 常駐を起動する。起動の回数の制限に掛かっていれば、それを解いてから起動する。
    #
    # reset-failed は、ユニットが読み込まれていなければ「not loaded」と失敗する。
    # 自動起動を切って Frame を起動し直した後がそうであり、起動には差し支えないので、出力を捨てて結果も見ない。
    def self.start(systemctl : Systemctl = Systemctl.new) : Bool
      systemctl.run(["reset-failed", UNIT_NAME], quiet: true)
      systemctl.run(["start", UNIT_NAME])
    end

    # 常駐を止める。止めた常駐は、次にログインするまで（自動起動が有効なら）か `start` まで動かない。
    def self.stop(systemctl : Systemctl = Systemctl.new) : Bool
      systemctl.run(["stop", UNIT_NAME])
    end

    # ユニットを書き出して有効にし、起動する。自動更新のタイマーも有効にする。
    #
    # タイマーは update.auto_update が偽でも有効にする。起きても設定を見て何もせずに終わるだけであり、
    # 設定を真へ戻したときに install をやり直さずに済む。
    def self.install(executable : String, directory : String = Paths.systemd_directory, systemctl : Systemctl = Systemctl.new) : Bool
      Dir.mkdir_p(directory)
      units(executable).each do |name, content|
        path = File.join(directory, name)
        File.write(path, content)
        Log.info { "ユニットを書き出した: #{path}" }
      end

      systemctl.run(["daemon-reload"]) &&
        systemctl.run(["enable", UNIT_NAME]) &&
        # 既に動いていれば、書き換えたユニットと実行ファイルで起動し直す。
        systemctl.run(["restart", UNIT_NAME]) &&
        systemctl.run(["enable", "--now", UPDATE_TIMER_NAME])
    end

    # ユニットを止めて無効にし、消す。
    #
    # 止めるのに失敗しても先へ進む。ユニットが既に無効な場合も disable は失敗を返しうるためである。
    def self.uninstall(directory : String = Paths.systemd_directory, systemctl : Systemctl = Systemctl.new) : Bool
      systemctl.run(["disable", "--now", UPDATE_TIMER_NAME])
      systemctl.run(["disable", "--now", UNIT_NAME])
      {UNIT_NAME, UPDATE_UNIT_NAME, UPDATE_TIMER_NAME}.each do |name|
        File.delete?(File.join(directory, name))
      end
      Log.info { "ユニットを消した: #{directory}" }
      systemctl.run(["daemon-reload"])
    end

    # 常駐を起動し直す。更新で実行ファイルを置き換えた後に呼ぶ。
    def self.restart(systemctl : Systemctl = Systemctl.new) : Bool
      systemctl.run(["restart", UNIT_NAME])
    end
  end
end
