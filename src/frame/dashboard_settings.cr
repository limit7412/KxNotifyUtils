require "log"
require "../dashboard/models"
require "../dashboard/settings_form"
require "../update/models"
require "./config"

module Frame
  # ダッシュボードの設定画面の中身。Frame 版が使う。
  #
  # Frame には設定ウィンドウが無く、設定を変える画面はここだけである。
  # タブの並びと名前は PC 版の設定ウィンドウに合わせ、同じ種類の項目は同じタブへ置く。
  # 既定の通知設定とアプリ別ルールのタブは、PC 版と同じもの（Dashboard::SettingsForm）を使う。
  # 保存の流れも同じである。押した値は下書きへ入るだけで、保存のボタンを押したときに検証して書き、動作へ反映する。
  #
  # PC 版にあって Frame 版に無いタブは、システムヘルスと SteamVR である。
  # システムヘルスは Windows の計測値を読む通知元で、SteamVR のタブは自動起動の登録を扱う。どちらも Frame には対象が無い。
  # 「PC 版からの中継」は Frame 版だけのタブである。
  #
  # 中継のポートと共有トークン、ダッシュボードそのものの有効と無効は、画面に置かない。
  # 押し間違えると PC 版からつながらなくなったり、画面から元へ戻せなくなったりする。これらは設定ファイルで変える。
  class DashboardSettings < Dashboard::SettingsForm
    Log = ::Log.for("dashboard")

    KEY_SAVE    = Dashboard::SETTINGS_SAVE
    KEY_DISCARD = Dashboard::SETTINGS_DISCARD
    KEY_TEST    = "action.test"

    REPOSITORY_URL = "https://github.com/limit7412/KxNotifyUtils"

    # 残量のしきい値を 1 回押して動かす幅。
    PERCENT_STEP = 5

    # 設定の外にある状態と操作。composition root が渡す。
    class Hooks
      # 観測したアプリ。app_id からアプリ名を引く。
      property observed_apps : Proc(Hash(String, String)) = -> { {} of String => String }
      # デスクトップの通知を読めているかを表す文。
      property desktop_status : Proc(String) = -> { "" }
      # 中継しているか（一時停止していないか）と、睡眠中のため止めているか。
      property relaying : Proc(Bool) = -> { true }
      property sleeping : Proc(Bool) = -> { false }

      property on_toggle_pause : Proc(Nil) = -> { }
      property on_toggle_sleep : Proc(Nil) = -> { }
      property on_send_test : Proc(::Config::Resolved, Nil) = ->(_settings : ::Config::Resolved) { }

      # 自動起動が有効か。常駐が systemd のユニットとして入っていなければ nil を返す。
      property autostart : Proc(Bool?) = -> { nil.as(Bool?) }
      # 自動起動を切り替える。切り替えられたら true を返す。
      property on_set_autostart : Proc(Bool, Bool) = ->(_enabled : Bool) { false }
      # 常駐を終える。
      property on_quit : Proc(Nil) = -> { }

      # 更新の状態を表す行（追っているチャンネル、最後の確認、いまの状態）。
      property update_lines : Proc(Array(String)) = -> { [] of String }
      # 更新を確認している最中か。
      property update_checking : Proc(Bool) = -> { false }
      # 確認か更新が進んでいるか。進んでいる間は、更新のボタンを押せなくする。
      property update_busy : Proc(Bool) = -> { false }
      # 「今すぐ更新」を使えるか。常駐が systemd のユニットとして入っていなければ使えない。
      property update_installed : Proc(Bool) = -> { false }
      # 新しい版があるかを確かめる。結果は update_lines に出る。
      property on_update_check : Proc(Nil) = -> { }
      # 更新を始める。下の帯へ出す文を返す。
      property on_update_run : Proc(String) = -> { "" }
    end

    # 終了や更新のボタンを 1 回押してから、もう 1 回を待つ長さ。過ぎたら押す前へ戻す。
    QUIT_CONFIRM = 5.seconds

    KEY_AUTOSTART    = "runtime.autostart"
    KEY_QUIT         = "runtime.quit"
    KEY_UPDATE_CHECK = "update.check"
    KEY_UPDATE_RUN   = "update.run"

    getter hooks : Hooks

    @quit_armed_at : Time::Instant? = nil
    @update_armed_at : Time::Instant? = nil

    # current はいまの設定を返す。save は設定を書き出して反映し、できなかったときは理由の文を返す。
    def initialize(
      @current : -> Config,
      @translate : Proc(String, Hash(String, String), String),
      @save : Proc(Config, String?),
      @version : String = "",
      @hooks : Hooks = Hooks.new,
    )
      super(@translate)
      @base = @current.call
      @draft = @base.copy
      @external = false
      reset_draft
    end

    private def observed_apps : Hash(String, String)
      @hooks.observed_apps.call
    end

    private def can_open_url? : Bool
      false
    end

    private def open_url(url : String) : Nil
    end

    # 画面に並べるタブ。呼ぶたびに、いまの下書きと状態から作り直す。
    def tabs : Array(Dashboard::SettingsTab)
      follow_config
      @press.clear
      @type.clear
      [
        tab("general", t("settings.tab.general")) { general_tab },
        tab("sleep", t("settings.tab.sleep")) { sleep_schedule_rows },
        tab("sources", t("settings.tab.sources")) { sources_tab },
        tab("sinks", t("settings.tab.sinks")) { sinks_tab },
        tab("relay", t("dashboard.settings.frame.relay_tab")) { relay_tab },
        tab("defaults", t("settings.tab.defaults")) { defaults_tab },
        tab("rules", t("settings.tab.rules")) { rules_tab },
        tab("about", t("settings.tab.about")) { about_tab },
        tab("runtime", t("dashboard.settings.pc.runtime_tab")) { runtime_tab },
      ]
    end

    # 下の帯。テスト通知と保存のボタン、保存の結果や誤りの文を持つ。
    def bar : Dashboard::SettingsBar
      changed = dirty?
      message = @message
      message = t("settings.external_change") if message.empty? && @external && changed
      Dashboard::SettingsBar.new(
        message: message,
        dirty: changed,
        buttons: [
          Dashboard::Setting.new(KEY_TEST, t("settings.footer.send_test"), Dashboard::SettingKind::Button, on: true),
          Dashboard::Setting.new(KEY_SAVE, t("settings.footer.save"), Dashboard::SettingKind::Button, value: "primary", on: true),
        ],
      )
    end

    # 保存していない変更があるか。
    def dirty? : Bool
      config, _ = collect
      config.nil? || config.to_json != @current.call.to_json
    end

    # 行やボタンが押された。direction は -1（前、減らす）、0（切り替え、押す）、1（次、増やす）。
    def press(key : String, direction : Int32) : Nil
      # 終了の確かめは、続けて押したときだけ通す。ほかを押したら、押す前へ戻す。
      @quit_armed_at = nil unless key == KEY_QUIT
      @update_armed_at = nil unless key == KEY_UPDATE_RUN
      case key
      when KEY_SAVE    then save
      when KEY_DISCARD then discard
      when KEY_TEST    then send_test
      else                  press_row(key, direction)
      end
    end

    # 設定が外で変わっていたら追う。編集していなければ読み直し、編集中なら変わったことだけを知らせる。
    private def follow_config : Nil
      current = @current.call
      return if current.same?(@base)

      config, _ = collect
      if @edited && (config.nil? || config.to_json != @base.to_json)
        @base = current
        @external = true
      else
        reset_draft
      end
    end

    private def reset_draft : Nil
      @base = @current.call
      @draft = @base.copy
      load_draft
      @edited = false
      @external = false
    end

    private def discard : Nil
      reset_draft
      @message = ""
    end

    private def save : Nil
      config = checked("settings.dialog.cannot_save")
      return unless config

      if failure = @save.call(config)
        @message = failure
      else
        reset_draft
        @message = t("settings.dialog.saved_body")
      end
    end

    # テスト通知は保存せず、編集中の既定の通知設定で送る。保存と同じ検証を通す。
    private def send_test : Nil
      config = checked("settings.dialog.cannot_send_test")
      return unless config

      @hooks.on_send_test.call(config.defaults.to_resolved)
      @message = t("dashboard.settings.pc.test_sent")
    end

    # 画面の値から組み立てた設定を、検証して返す。通らなければ、理由を帯へ出して nil を返す。
    private def checked(title : String) : Config?
      config, errors = collect
      errors = config.validate if config
      return config if config && errors.empty?

      @message = failure(title, errors)
      nil
    end

    private def general_tab : Nil
      choice("log_level", t("settings.general.log_level"), LOG_LEVELS)
      choice("language", t("settings.general.language"), LANGUAGES)
      note(t("settings.general.language_note"))

      heading(t("settings.general.update_group"))
      check("update.auto_update", t("dashboard.settings.frame.auto_update"))
      choice("update_channel", t("settings.general.update_channel"), UPDATE_CHANNELS, "update_channel")

      resident_rows
    end

    # 自動起動の切り替えと、常駐の終了。
    #
    # どちらも設定ファイルの項目ではない。自動起動は systemd のユニットの状態であり、終了は操作である。
    # 保存を待たず、押したときに働く。
    private def resident_rows : Nil
      heading(t("dashboard.settings.frame.resident_group"))
      autostart = @hooks.autostart.call
      @rows << Dashboard::Setting.new(
        KEY_AUTOSTART, t("dashboard.settings.frame.autostart"), Dashboard::SettingKind::Toggle, on: autostart || false)
      if autostart.nil?
        note(t("dashboard.settings.frame.autostart_not_installed"))
      else
        @press[KEY_AUTOSTART] = ->(_direction : Int32) do
          @message = t("dashboard.settings.frame.autostart_failed") unless @hooks.on_set_autostart.call(!autostart)
        end
      end

      # 押し間違いで常駐を止めないよう、2 回押して終える。
      armed = quit_armed?
      label = t(armed ? "dashboard.settings.frame.quit_confirm" : "dashboard.settings.frame.quit")
      button(KEY_QUIT, label) do
        if quit_armed?
          @message = t("dashboard.settings.frame.quitting")
          @hooks.on_quit.call
        else
          @quit_armed_at = Time.instant
          # 終えたあとの戻し方は、押したときに下の帯へ出す。常に出しておくと、この枠が 1 枚に収まらない。
          @message = t("dashboard.settings.frame.quit_note")
        end
      end
    end

    private def quit_armed? : Bool
      armed_at = @quit_armed_at
      !armed_at.nil? && Time.instant - armed_at < QUIT_CONFIRM
    end

    private def sources_tab : Nil
      heading(t("dashboard.settings.frame.desktop_group"))
      check("desktop.enabled", t("settings.sources.enable"))
      check("desktop.serve", t("dashboard.settings.frame.desktop_serve"))
      note(t("dashboard.settings.frame.desktop_note"))
      note(t("dashboard.settings.frame.desktop_state", {"status" => @hooks.desktop_status.call}))

      heading(t("dashboard.settings.frame.battery_group"))
      check("battery.enabled", t("settings.sources.enable"))
      # 2 回目は 1 回目より小さく保つ。同じか上にすると、1 回目の通知が出る前に 2 回目が出る。
      low = @numbers["battery.low_percent"]? || BatterySection::PERCENT_RANGE.begin
      critical = @numbers["battery.critical_percent"]? || BatterySection::PERCENT_RANGE.begin
      spin("battery.low_percent", t("dashboard.settings.frame.battery_low"), critical + 1, BatterySection::PERCENT_RANGE.end, PERCENT_STEP)
      spin("battery.critical_percent", t("dashboard.settings.frame.battery_critical"), BatterySection::PERCENT_RANGE.begin, low - 1, PERCENT_STEP)

      service_status_rows(show_feed_environment?)
      note(t("dashboard.settings.frame.service_status_note"))
    end

    # 取得先の切り替えを画面に出すか。条件は PC 版と同じで、プレリリースの版と、取得先が既に本番でないときに出す。
    private def show_feed_environment? : Bool
      stable = ::Update::Version.parse?(@version).try(&.stable?) || false
      !stable || @draft.service_status.feed_environment != "prod"
    end

    private def sinks_tab : Nil
      heading("XSOverlay")
      note(t("dashboard.settings.frame.sink_note"))
      spin("xsoverlay.websocket_port", t("settings.sinks.websocket_port"), Config::PORT_RANGE.begin, Config::PORT_RANGE.end)
    end

    private def relay_tab : Nil
      check("relay.enabled", t("dashboard.settings.frame.relay_enabled"))
      check("relay.advertise", t("dashboard.settings.frame.relay_advertise"))
      note(t("dashboard.settings.frame.relay_note"))
      entry("relay.title_prefix", t("dashboard.settings.frame.relay_title_prefix"))
      note(t("dashboard.settings.frame.relay_title_prefix_note"))
    end

    private def about_tab : Nil
      note("KxNotifyUtils #{@version}")
      note(REPOSITORY_URL)
      update_rows
    end

    # 更新の状態と、確認と実行のボタン。
    #
    # 自動で更新するかと追うチャンネルは設定ファイルの項目であり、全般のタブで変えて保存する。
    # ここのボタンは操作であり、保存を待たず、押したときに働く。
    private def update_rows : Nil
      heading(t("dashboard.settings.frame.update_group"))
      @hooks.update_lines.call.each { |line| note(line) }

      busy = @hooks.update_busy.call
      checking = @hooks.update_checking.call
      check_label = t(checking ? "dashboard.settings.frame.update_checking" : "tray.menu.check_update")
      button(KEY_UPDATE_CHECK, check_label, enabled: !busy) do
        # 確かめるのは保存してあるチャンネルである。画面で変えたまま押すと、別のチャンネルの結果を見ることになる。
        if dirty?
          @message = t("dashboard.settings.pc.update_unsaved")
        else
          @message = ""
          @hooks.on_update_check.call
        end
      end

      # 更新すると常駐が起動し直し、このタブが一度消える。押し間違いで起こさないよう、2 回押して始める。
      installed = @hooks.update_installed.call
      armed = update_armed?
      run_label = t(armed ? "dashboard.settings.frame.update_confirm" : "dashboard.settings.frame.update_run")
      button(KEY_UPDATE_RUN, run_label, enabled: installed && !busy) do
        if dirty?
          @message = t("dashboard.settings.pc.update_unsaved")
        elsif update_armed?
          @update_armed_at = nil
          @message = @hooks.on_update_run.call
        else
          @update_armed_at = Time.instant
          @message = t("dashboard.settings.frame.update_run_note")
        end
      end
      note(t("dashboard.settings.frame.update_not_installed")) unless installed
      note(t("dashboard.settings.frame.update_note"))
    end

    private def update_armed? : Bool
      armed_at = @update_armed_at
      !armed_at.nil? && Time.instant - armed_at < QUIT_CONFIRM
    end

    # 保存を待たず、押したときに働く操作。設定ファイルには残らない。
    private def runtime_tab : Nil
      note(t("dashboard.settings.frame.runtime_note"))
      @rows << Dashboard::Setting.new("runtime.relaying", t("dashboard.settings.pc.relaying"), Dashboard::SettingKind::Toggle, on: @hooks.relaying.call)
      @press["runtime.relaying"] = ->(_direction : Int32) { @hooks.on_toggle_pause.call }
      @rows << Dashboard::Setting.new("runtime.sleeping", t("dashboard.settings.pc.sleeping"), Dashboard::SettingKind::Toggle, on: @hooks.sleeping.call)
      @press["runtime.sleeping"] = ->(_direction : Int32) { @hooks.on_toggle_sleep.call }
    end

    # 下書きを画面の値へ流し込む。
    private def load_draft : Nil
      @texts.clear
      @checks.clear
      @choices.clear
      @numbers.clear

      @choices["log_level"] = @draft.log_level
      @choices["language"] = @draft.language
      @checks["update.auto_update"] = @draft.update.auto_update
      @choices["update_channel"] = @draft.update.channel
      load_sleep(@draft.sleep.schedule, @draft.sleep.manual_duration_h)

      @checks["desktop.enabled"] = @draft.desktop.enabled
      @checks["desktop.serve"] = @draft.desktop.serve
      @checks["battery.enabled"] = @draft.battery.enabled
      @numbers["battery.low_percent"] = @draft.battery.low_percent
      @numbers["battery.critical_percent"] = @draft.battery.critical_percent
      load_service_status(@draft.service_status)

      @numbers["xsoverlay.websocket_port"] = @draft.xsoverlay.websocket_port
      @checks["relay.enabled"] = @draft.relay.enabled
      @checks["relay.advertise"] = @draft.relay.advertise
      @texts["relay.title_prefix"] = @draft.relay.title_prefix

      load_notification(@draft.defaults, @draft.filter, @draft.rules)
    end

    # 画面の値から設定を組み立てる。数値として読めない値があれば、設定は返さない。
    # 画面に無い項目（中継のポートとトークンなど）は下書きのものを引き継ぐ。
    private def collect : {Config?, Array(String)}
      errors = [] of String

      config = @draft.copy
      config.log_level = selected("log_level", LOG_LEVELS)
      config.language = selected("language", LANGUAGES)
      config.update.auto_update = checked?("update.auto_update")
      config.update.channel = selected("update_channel", UPDATE_CHANNELS)
      config.sleep.manual_duration_h = collect_sleep(config.sleep.schedule)

      config.desktop.enabled = checked?("desktop.enabled")
      config.desktop.serve = checked?("desktop.serve")
      config.battery.enabled = checked?("battery.enabled")
      config.battery.low_percent = number_value("battery.low_percent")
      config.battery.critical_percent = number_value("battery.critical_percent")
      collect_service_status(config.service_status, show_feed_environment?)

      config.xsoverlay.websocket_port = number_value("xsoverlay.websocket_port")
      config.relay.enabled = checked?("relay.enabled")
      config.relay.advertise = checked?("relay.advertise")
      # 前後の空白も印の一部である。「PC: 」の末尾の空白が、件名との区切りになる。
      config.relay.title_prefix = text("relay.title_prefix")

      config.rules = collect_notification(config.defaults, config.filter, errors)

      return {nil, errors} unless errors.empty?
      {config, errors}
    end
  end
end
