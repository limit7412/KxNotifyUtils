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
      def run(arguments : Array(String)) : Bool
        Process.run(
          "systemctl", ["--user"] + arguments,
          output: Process::Redirect::Inherit, error: Process::Redirect::Inherit).success?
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

    # 常駐のユニットが書き出されているか。
    def self.installed?(directory : String = Paths.systemd_directory) : Bool
      File.exists?(File.join(directory, UNIT_NAME))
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
