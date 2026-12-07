# Steam Frame（aarch64 の SteamOS）で動かす版。
#
# Frame の XSOverlay へ通知を渡す中継と、その常駐に要る置き場所、設定、systemd のユニット、更新を担う。
module Frame
  # 設定、ログ、ユニットの置き場所。
  #
  # どれも利用者のホームの下に置く。SteamOS の更新はホームの外を上書きする前提であり、
  # sudo も使わないため、`~` の外には書かない。
  # 場所は XDG Base Directory の環境変数に従い、無ければその既定値を使う。
  module Paths
    APP_DIRECTORY_NAME = "KxNotifyUtils"
    EXECUTABLE_NAME    = "kx-notify-utils"

    # 設定。既定は ~/.config/KxNotifyUtils/。
    def self.config_directory(env = ENV) : String
      File.join(xdg("XDG_CONFIG_HOME", ".config", env), APP_DIRECTORY_NAME)
    end

    def self.config_path(env = ENV) : String
      File.join(config_directory(env), "frame.json")
    end

    # ログと状態。既定は ~/.local/state/KxNotifyUtils/。
    def self.state_directory(env = ENV) : String
      File.join(xdg("XDG_STATE_HOME", File.join(".local", "state"), env), APP_DIRECTORY_NAME)
    end

    def self.log_directory(env = ENV) : String
      File.join(state_directory(env), "logs")
    end

    # ダッシュボードのアイコンの「閉じる」で休んでいる間の記録。
    def self.standby_state_path(env = ENV) : String
      File.join(state_directory(env), "standby.json")
    end

    # 更新の進み具合と結末の記録。ダッシュボードの設定画面が読む。
    def self.update_state_path(env = ENV) : String
      File.join(state_directory(env), "update-state.json")
    end

    # 更新を 1 度に 1 つへ絞るためのロック。
    def self.update_lock_path(env = ENV) : String
      File.join(state_directory(env), "update.lock")
    end

    # systemd のユーザーユニットを置くディレクトリ。
    def self.systemd_directory(env = ENV) : String
      File.join(xdg("XDG_CONFIG_HOME", ".config", env), "systemd", "user")
    end

    # VR のメニューの「プログラムを起動」に出す .desktop。既定は ~/.local/share/applications/。
    def self.desktop_entry_path(env = ENV) : String
      File.join(xdg("XDG_DATA_HOME", File.join(".local", "share"), env), "applications", "#{EXECUTABLE_NAME}.desktop")
    end

    # 起動した実行ファイルの絶対パス。ユニットの ExecStart と、更新での置き換えに使う。
    def self.executable_path : String
      Process.executable_path || File.expand_path(PROGRAM_NAME)
    end

    # 取得しておいた新しい実行ファイル。
    #
    # 実行ファイルの隣に置くのは、置き換えが同じファイルシステム内のリネームで済むようにするためである。
    # ファイルシステムをまたぐと、リネームが中身の複写に化けて途中で失敗しうる。
    def self.staged_executable_path : String
      "#{executable_path}.new"
    end

    # XDG Base Directory の環境変数を読む。
    #
    # 仕様では、相対パスが入っていたら無効として扱い、既定値を使う。
    # 空の場合も同じである。どちらもそのまま使うと、起動した場所によって置き場所が変わる。
    def self.xdg(variable : String, fallback : String, env = ENV) : String
      value = env[variable]?
      return value if value && !value.empty? && Path.new(value).absolute?

      File.join(home(env), fallback)
    end

    private def self.home(env) : String
      env["HOME"]?.presence || Path.home.to_s
    end
  end
end
