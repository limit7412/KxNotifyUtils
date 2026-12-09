require "log"
require "json"
require "../config/models"
require "../config/usecase"
require "../service_status/models"
require "../system_health/alert_form"
require "../system_health/models"
require "../system_health/rule_status"
require "../update/models"
require "../win_notification/models"
require "../xsoverlay/models"
require "./models"
require "./settings_form"

module Dashboard
  # ダッシュボードの設定画面の中身。PC 版が使う。
  #
  # 設定ウィンドウ（runtime/settings_window.cr）と同じタブを同じ順に並べ、タブの中の枠と項目も同じ順に並べる。
  # 変えられる内容も同じにしてある。文字を打つ項目は SteamVR のキーボードで打つ。
  # 保存の流れも同じである。押した値は下書きへ入るだけで、保存のボタンを押したときに検証して書き、動作へ反映する。
  #
  # 設定ウィンドウと違うのは部品の形だけである。ダッシュボードの画面には 1 列の行しか無いので、
  # ルールの一覧は「選択中のルール」を前後へ送る行に、規則ごとのページは「表示する規則」を選ぶ行にしてある。
  # 末尾の「操作」のタブは設定ウィンドウに無い。トレイのメニューにある一時停止とおやすみモードを置く場所で、
  # VR の中からはトレイを押せないために足してある。この 2 つは保存を待たず、押したときに働く。
  class PcSettings < SettingsForm
    Log = ::Log.for("dashboard")

    TRANSPORTS   = %w[websocket udp]
    DESTINATIONS = %w[auto pc frame]

    REPOSITORY_URL = "https://github.com/limit7412/KxNotifyUtils"

    HEALTH_ENABLED_KEY = "sources.system_health.enabled"
    # システムヘルスのタブで「現在の状態」を表す名前。
    HEALTH_OVERVIEW = "overview"

    # 保存、取り消し、テスト通知の名前。
    KEY_SAVE    = SETTINGS_SAVE
    KEY_DISCARD = SETTINGS_DISCARD
    KEY_TEST    = "action.test"

    # 設定の外にある状態と操作。設定ウィンドウが composition root から受け取るものと同じである。
    class Hooks
      property access_status : Proc(String) = -> { "" }
      property steamvr_status : Proc(String) = -> { "" }
      property steamvr_connected : Proc(Bool) = -> { false }
      property update_status : Proc(String) = -> { "" }
      property update_url : Proc(String?) = -> { nil.as(String?) }
      property update_action : Proc({String, Bool}) = -> { {"", false} }
      property oyasumivr_status : Proc(String) = -> { "" }
      property system_health_status : Proc(String) = -> { "" }
      property system_health_rules : Proc(Array(SystemHealth::RuleStatus)) = -> { [] of SystemHealth::RuleStatus }
      # 観測したアプリ。app_id からアプリ名を引く。
      property observed_apps : Proc(Hash(String, String)) = -> { {} of String => String }
      # 中継しているか（一時停止していないか）と、睡眠中のため止めているか。
      property relaying : Proc(Bool) = -> { true }
      property sleeping : Proc(Bool) = -> { false }
      # 設定ファイルへ書いてよいか。更新の適用中は書かない。
      property writable : Proc(Bool) = -> { true }

      property on_steamvr_register : Proc(Nil) = -> { }
      property on_steamvr_unregister : Proc(Nil) = -> { }
      property on_open_notification_settings : Proc(Nil) = -> { }
      property on_update_check : Proc(Nil) = -> { }
      property on_update_action : Proc(Nil) = -> { }
      property on_open_frame_install : Proc(Nil) = -> { }
      property on_open_url : Proc(String, Nil) = ->(_url : String) { }
      property on_toggle_pause : Proc(Nil) = -> { }
      property on_toggle_sleep : Proc(Nil) = -> { }
      property on_send_test : Proc(::Config::Resolved, Nil) = ->(_settings : ::Config::Resolved) { }
      # 保存が通ったあとに呼ぶ。設定ウィンドウへ知らせるのに使う。
      property on_saved : Proc(Nil) = -> { }
    end

    getter hooks : Hooks

    def initialize(
      @config : ::Config::Usecase,
      @translate : Proc(String, Hash(String, String), String),
      @version : String,
      @licenses : String = "",
      @hooks : Hooks = Hooks.new,
    )
      super(@translate)
      @base = @config.current
      @draft = @base.dup_snapshot
      @health_page = HEALTH_OVERVIEW
      @external = false
      reset_draft
    end

    private def observed_apps : Hash(String, String)
      @hooks.observed_apps.call
    end

    private def can_open_url? : Bool
      true
    end

    private def open_url(url : String) : Nil
      @hooks.on_open_url.call(url)
    end

    # 画面に並べるタブ。呼ぶたびに、いまの下書きと状態から作り直す。
    def tabs : Array(SettingsTab)
      follow_config
      @press.clear
      @type.clear
      [
        tab("general", t("settings.tab.general")) { general_tab },
        tab("sleep", t("settings.tab.sleep")) { sleep_tab },
        tab("sources", t("settings.tab.sources")) { sources_tab },
        tab("health", t("settings.tab.health")) { health_tab },
        tab("sinks", t("settings.tab.sinks")) { sinks_tab },
        tab("defaults", t("settings.tab.defaults")) { defaults_tab },
        tab("rules", t("settings.tab.rules")) { rules_tab },
        tab("steamvr", "SteamVR") { steamvr_tab },
        tab("about", t("settings.tab.about")) { about_tab },
        tab("runtime", t("dashboard.settings.pc.runtime_tab")) { runtime_tab },
      ]
    end

    # 下の帯。テスト通知と保存のボタン、保存の結果や誤りの文を持つ。
    def bar : SettingsBar
      changed = dirty?
      message = @message
      message = t("settings.external_change") if message.empty? && @external && changed
      SettingsBar.new(
        message: message,
        dirty: changed,
        buttons: [
          Setting.new(KEY_TEST, t("settings.footer.send_test"), SettingKind::Button, on: true),
          Setting.new(KEY_SAVE, t("settings.footer.save"), SettingKind::Button, value: "primary", on: true),
        ],
      )
    end

    # 保存していない変更があるか。設定ウィンドウが閉じる前に確かめるのと同じ比べ方をする。
    def dirty? : Bool
      root, _ = collect
      root.nil? || root.to_json != @config.current.to_json
    end

    # 行やボタンが押された。direction は -1（前、減らす）、0（切り替え、押す）、1（次、増やす）。
    def press(key : String, direction : Int32) : Nil
      case key
      when KEY_SAVE    then save
      when KEY_DISCARD then discard
      when KEY_TEST    then send_test
      else                  press_row(key, direction)
      end
    end

    # 設定が外で変わっていたら追う。
    #
    # 編集していなければ、読み直した内容をそのまま映す。古い下書きを残すと、あとで 1 項目だけ直して保存したときに、
    # 外で変えたほかの項目まで古い値へ戻してしまう。編集中なら捨てず、変わったことだけを知らせる。
    private def follow_config : Nil
      return if @config.current.same?(@base)

      if @edited && differs_from_base?
        @base = @config.current
        @external = true
      else
        reset_draft
      end
    end

    # 下書きが、読み込んだときの設定と違うか。
    #
    # 押した値を元へ戻したあとは、編集した印が残っていても、捨てるものが無い。
    # 印だけで判断すると、変更を残していないのに、外で変わった設定を古い下書きで上書きできてしまう。
    # アプリが書く記録（SteamVR の登録、知らせ済みの版）は下書きに含めないので、比べる前に揃える。
    private def differs_from_base? : Bool
      root, _ = collect
      return true unless root

      base = @base.dup_snapshot
      base.steamvr = root.steamvr
      base.update.notified_version = root.update.notified_version
      root.to_json != base.to_json
    end

    private def reset_draft : Nil
      @base = @config.current
      @draft = @base.dup_snapshot
      load_draft
      @edited = false
      @external = false
    end

    private def discard : Nil
      reset_draft
      @message = ""
    end

    private def save : Nil
      root, parse_errors = collect
      unless root
        @message = failure("settings.dialog.cannot_save", parse_errors)
        return
      end
      unless @hooks.writable.call
        @message = t("dashboard.settings.pc.updating")
        return
      end

      # 画面で全項目を確かめたうえでの保存なので、設定ウィンドウと同じく、読めなかったファイルもここで置き換える。
      errors = begin
        @config.save(root, overwrite_unreadable: true)
      rescue exception
        # 権限や容量の不足で書けなかった。下書きは残し、理由を帯へ出す。ヘッドセットの中ではログを読めない。
        Log.error(exception: exception) { "ダッシュボードから設定を保存できなかった" }
        @message = failure("settings.dialog.cannot_save", [exception.message || exception.class.name])
        return
      end
      if errors.empty?
        reset_draft
        @message = t("settings.dialog.saved_body")
        @hooks.on_saved.call
      else
        @message = failure("settings.dialog.cannot_save", errors.map(&.to_s))
      end
    end

    # テスト通知は保存せず、編集中の既定の通知設定で送る。保存と同じ検証を通す。
    private def send_test : Nil
      root, parse_errors = collect
      unless root
        @message = failure("settings.dialog.cannot_send_test", parse_errors)
        return
      end

      errors = @config.validate(root)
      unless errors.empty?
        @message = failure("settings.dialog.cannot_send_test", errors.map(&.to_s))
        return
      end

      @hooks.on_send_test.call(root.defaults.to_resolved)
      @message = t("dashboard.settings.pc.test_sent")
    end

    # 以降はタブである。枠と項目の順は設定ウィンドウの build_*_tab と同じにしてある。

    private def general_tab : Nil
      choice("log_level", t("settings.general.log_level"), LOG_LEVELS)
      choice("language", t("settings.general.language"), LANGUAGES)
      note(t("settings.general.language_note"))

      heading(t("settings.general.update_group"))
      check("update.check_enabled", t("settings.general.update_check"))
      choice("update_channel", t("settings.general.update_channel"), UPDATE_CHANNELS, "update_channel")
    end

    private def sleep_tab : Nil
      sleep_schedule_rows

      heading("OyasumiVR")
      check("sleep.oyasumivr.enabled", t("settings.sleep.oyasumivr_enabled"))
      spin("sleep.oyasumivr.poll_interval_s", t("settings.sleep.oyasumivr_interval"), 1, 60)
      note(t("settings.sleep.oyasumivr_status", {"status" => @hooks.oyasumivr_status.call}))
      note(t("settings.sleep.oyasumivr_note"))
    end

    private def sources_tab : Nil
      heading(t("settings.sources.windows_group"))
      check("sources.windows.enabled", t("settings.sources.enable"))
      spin("sources.windows.polling_interval_ms", t("settings.sources.polling_interval"), 100, 5000, 100)
      note(t("settings.sources.access_status", {"status" => @hooks.access_status.call}))
      button("open.notification_settings", t("settings.sources.open_windows_settings")) do
        @hooks.on_open_notification_settings.call
      end

      service_status_rows(show_feed_environment?)

      heading(t("settings.sources.system_health_group"))
      check(HEALTH_ENABLED_KEY, t("settings.sources.enable"))
      note(health_summary_text(@hooks.system_health_rules.call))
      # 名前が "tab:" で始まるボタンは、画面の側がそのタブへ移す。ここでは何もしない。
      @rows << Setting.new("tab:health", t("settings.sources.system_health_open"), SettingKind::Button, on: true)
    end

    # 取得先の切り替えを画面に出すか。条件は設定ウィンドウと同じである。
    private def show_feed_environment? : Bool
      stable = Update::Version.parse?(@version).try(&.stable?) || false
      return true unless stable

      ServiceStatus::Settings.from_section(@draft.source(ServiceStatus::SOURCE_ID)).feed_environment != "prod"
    end

    private def health_summary_text(statuses : Array(SystemHealth::RuleStatus)) : String
      summary = SystemHealth::RuleStatus.summary(statuses)
      return t("settings.sources.system_health_stopped") unless summary.monitoring
      t("settings.sources.system_health_monitoring", {
        "firing"  => summary.firing.to_s,
        "pending" => summary.pending.to_s,
      })
    end

    private def health_tab : Nil
      note(t("settings.health.trial_note"))
      # 監視対象のタブにあるチェックと同じ項目である。値は 1 つで、どちらで変えても両方に表れる。
      check(HEALTH_ENABLED_KEY, t("settings.sources.enable"))
      spin(
        "sources.system_health.polling_interval_s", t("settings.health.interval"),
        SystemHealth::Settings::POLLING_INTERVAL_RANGE,
      )
      note(t("settings.health.status", {"status" => @hooks.system_health_status.call}))

      # 設定ウィンドウは規則ごとにページを分けている。ここでは、出すページを選ぶ行にする。
      pages = [HEALTH_OVERVIEW] + SystemHealth::RULES.map(&.id)
      current = pages.includes?(@health_page) ? @health_page : HEALTH_OVERVIEW
      shown = current == HEALTH_OVERVIEW ? t("settings.health.overview") : health_rule_label(current)
      @rows << Setting.new("health.page", t("dashboard.settings.pc.health_page"), SettingKind::Choice, value: shown)
      @press["health.page"] = ->(direction : Int32) do
        index = pages.index(@health_page) || 0
        @health_page = pages[(index + (direction.zero? ? 1 : direction)) % pages.size]
      end

      if current == HEALTH_OVERVIEW
        health_overview
      else
        SystemHealth::RULES.find { |definition| definition.id == current }.try { |definition| health_rule(definition) }
      end

      note(t("settings.health.clear_note"))
      note(t("settings.health.gpu_note"))
    end

    private def health_overview : Nil
      note(t("settings.health.overview_note"))
      statuses = @hooks.system_health_rules.call
      SystemHealth::RULES.each do |definition|
        status = statuses.find { |candidate| candidate.rule.id == definition.id }
        state = status ? health_state_text(status) : t("settings.health.state.stopped")
        value = status ? health_value_text(status) : ""
        note("#{health_rule_label(definition.id)}: #{state}#{value.empty? ? "" : "\n#{value}"}")
      end
    end

    private def health_state_text(status : SystemHealth::RuleStatus) : String
      t("settings.health.state.#{status.state.to_s.downcase}", status.placeholders)
    end

    private def health_value_text(status : SystemHealth::RuleStatus) : String
      values = status.placeholders
      unless status.rule.definition.threshold_adjustable?
        flag = status.flag?
        values["value"] = if flag.nil?
                            SystemHealth::RuleStatus::UNKNOWN_VALUE
                          else
                            t("settings.health.flag.#{flag ? "on" : "off"}")
                          end
      end
      t("settings.health.current.#{status.rule.id}", values)
    end

    private def health_rule(definition : SystemHealth::RuleDefinition) : Nil
      key = "health.#{definition.id}"
      note(t("settings.health.description.#{definition.id}"))
      check("#{key}.enabled", t("settings.health.enabled"))
      if definition.threshold_adjustable?
        entry("#{key}.threshold", t("settings.health.threshold.#{definition.id}"), numeric: true)
      end
      if definition.secondary
        entry("#{key}.secondary_threshold", t("settings.health.secondary.#{definition.id}"), numeric: true)
      end
      if definition.threshold_adjustable?
        entry("#{key}.clear_threshold", t("settings.health.clear_threshold"), numeric: true, blank: true)
      end
      spin("#{key}.for_s", t("settings.health.for_s"), SystemHealth::Settings::FOR_RANGE)
      spin("#{key}.cooldown_s", t("settings.health.cooldown_s"), SystemHealth::Settings::COOLDOWN_RANGE, 10)
      check("#{key}.notify_clear", t("settings.health.notify_clear"))
    end

    private def health_rule_label(id : String) : String
      t("settings.health.rule.#{id}")
    end

    private def sinks_tab : Nil
      heading("XSOverlay")
      check("sinks.xsoverlay.enabled", t("settings.sinks.enable"))
      choice("sinks.xsoverlay.destination", t("settings.sinks.destination"), DESTINATIONS, "destination")
      choice("sinks.xsoverlay.transport", t("settings.sinks.transport"), TRANSPORTS, "transport")
      entry("sinks.xsoverlay.host", t("settings.sinks.host"))
      spin("sinks.xsoverlay.websocket_port", t("settings.sinks.websocket_port"), 1, 65535)
      spin("sinks.xsoverlay.udp_port", t("settings.sinks.udp_port"), 1, 65535)
      entry("sinks.xsoverlay.frame_host", t("settings.sinks.frame_host"))
      spin("sinks.xsoverlay.frame_relay_port", t("settings.sinks.frame_relay_port"), 1, 65535)
      entry("sinks.xsoverlay.frame_token", t("settings.sinks.frame_token"))
      note(t("settings.sinks.frame_note"))
      # 画面は PC のデスクトップに開き、VR の中では押しても何も変わらない。開いた場所を下の帯で知らせる。
      button("open.frame_install", t("tray.menu.frame_install")) do
        @hooks.on_open_frame_install.call
        @message = t("dashboard.settings.pc.frame_install_opened")
      end
      note(t("dashboard.settings.pc.frame_install_desktop_note"))
      note(t("settings.sinks.frame_install_note"))
    end

    private def steamvr_tab : Nil
      note(t("settings.steamvr.status", {"status" => @hooks.steamvr_status.call}))
      # 登録も解除も、SteamVR につながっていなければ通らない。その間は押せなくする。
      connected = @hooks.steamvr_connected.call
      button("steamvr.register", t("settings.steamvr.register"), enabled: connected) { @hooks.on_steamvr_register.call }
      button("steamvr.unregister", t("settings.steamvr.unregister"), enabled: connected) { @hooks.on_steamvr_unregister.call }
      note(t("settings.steamvr.note"))
      check("dashboard.enabled", t("settings.steamvr.dashboard"))
      note(t("settings.steamvr.dashboard_note"))
    end

    private def about_tab : Nil
      note("KxNotifyUtils #{@version}")
      button("open.repository", t("settings.about.open_repository", {"url" => REPOSITORY_URL})) do
        @hooks.on_open_url.call(REPOSITORY_URL)
      end

      note(@hooks.update_status.call)
      # トレイメニューの「更新を確認」と同じ確認を行う。結果は上の行に出る。
      button("update.check", t("tray.menu.check_update")) { @hooks.on_update_check.call }
      url = @hooks.update_url.call
      button("update.open", t("settings.about.update_open"), enabled: !url.nil?) do
        @hooks.update_url.call.try { |target| @hooks.on_open_url.call(target) }
      end
      label, enabled = @hooks.update_action.call
      button("update.action", label, enabled: enabled) do
        # 適用は再起動を伴う。保存していない変更があれば、設定ウィンドウと同じく先に知らせて止める。
        if dirty?
          @message = t("dashboard.settings.pc.update_unsaved")
        else
          @hooks.on_update_action.call
        end
      end

      heading(t("settings.about.licenses"))
      document(@licenses) unless @licenses.empty?
    end

    # トレイのメニューにある操作。設定ファイルには残らず、押したときに働く。
    private def runtime_tab : Nil
      note(t("dashboard.settings.pc.runtime_note"))
      @rows << Setting.new("runtime.relaying", t("dashboard.settings.pc.relaying"), SettingKind::Toggle, on: @hooks.relaying.call)
      @press["runtime.relaying"] = ->(_direction : Int32) { @hooks.on_toggle_pause.call }
      @rows << Setting.new("runtime.sleeping", t("dashboard.settings.pc.sleeping"), SettingKind::Toggle, on: @hooks.sleeping.call)
      @press["runtime.sleeping"] = ->(_direction : Int32) { @hooks.on_toggle_sleep.call }
    end

    # 下書きを画面の値へ流し込む。設定ウィンドウの load_draft と同じ項目を同じ形で持つ。
    private def load_draft : Nil
      @texts.clear
      @checks.clear
      @choices.clear
      @numbers.clear

      @choices["log_level"] = @draft.log_level
      @choices["language"] = @draft.language
      @choices["update_channel"] = @draft.update.channel
      @checks["update.check_enabled"] = @draft.update.check_enabled
      @checks["dashboard.enabled"] = @draft.dashboard.enabled
      load_sleep(@draft.sleep.schedule, @draft.sleep.manual_duration_h)
      @checks["sleep.oyasumivr.enabled"] = @draft.sleep.oyasumivr.enabled
      @numbers["sleep.oyasumivr.poll_interval_s"] = @draft.sleep.oyasumivr.poll_interval_s

      windows = WinNotification::Settings.from_section(@draft.source(WinNotification::SOURCE_ID))
      @checks["sources.windows.enabled"] = windows.enabled
      @numbers["sources.windows.polling_interval_ms"] = windows.polling_interval_ms

      load_service_status(ServiceStatus::Settings.from_section(@draft.source(ServiceStatus::SOURCE_ID)))

      health = SystemHealth::Settings.from_section(@draft.source(SystemHealth::SOURCE_ID))
      @checks[HEALTH_ENABLED_KEY] = health.enabled
      @numbers["sources.system_health.polling_interval_s"] = health.polling_interval_s
      SystemHealth::RULES.each do |definition|
        key = "health.#{definition.id}"
        form = SystemHealth::AlertForm.from(definition, health.alerts[definition.id]?)
        @checks["#{key}.enabled"] = form.enabled?
        @texts["#{key}.threshold"] = form.threshold
        @texts["#{key}.clear_threshold"] = form.clear_threshold
        @texts["#{key}.secondary_threshold"] = form.secondary_threshold
        @numbers["#{key}.for_s"] = form.for_s
        @numbers["#{key}.cooldown_s"] = form.cooldown_s
        @checks["#{key}.notify_clear"] = form.notify_clear?
      end

      xsoverlay = XSOverlay::Settings.from_section(@draft.sink(XSOverlay::SINK_ID))
      @checks["sinks.xsoverlay.enabled"] = xsoverlay.enabled
      @choices["sinks.xsoverlay.transport"] = xsoverlay.transport.to_s.downcase
      @numbers["sinks.xsoverlay.websocket_port"] = xsoverlay.websocket_port
      @numbers["sinks.xsoverlay.udp_port"] = xsoverlay.udp_port
      @choices["sinks.xsoverlay.destination"] = xsoverlay.destination.to_s.downcase
      @texts["sinks.xsoverlay.host"] = xsoverlay.host
      @texts["sinks.xsoverlay.frame_host"] = xsoverlay.frame_host
      @numbers["sinks.xsoverlay.frame_relay_port"] = xsoverlay.frame_relay_port
      @texts["sinks.xsoverlay.frame_token"] = xsoverlay.frame_token

      load_notification(@draft.defaults, @draft.filter, @draft.rules)
    end

    # 画面の値から設定を組み立てる。設定ウィンドウの collect と同じ手順である。
    # 数値として読めない値があれば、設定は返さない。
    private def collect : {::Config::Root?, Array(String)}
      errors = [] of String

      root = @draft.dup_snapshot
      root.log_level = selected("log_level", LOG_LEVELS)
      root.language = selected("language", LANGUAGES)
      root.update.channel = selected("update_channel", UPDATE_CHANNELS)
      root.update.check_enabled = checked?("update.check_enabled")
      root.dashboard.enabled = checked?("dashboard.enabled")
      # 知らせ済みの版はアプリが書き込む記録である。下書きの古い記録で上書きしない。
      root.update.notified_version = @config.current.update.notified_version
      root.sleep.manual_duration_h = collect_sleep(root.sleep.schedule)
      root.sleep.oyasumivr.enabled = checked?("sleep.oyasumivr.enabled")
      root.sleep.oyasumivr.poll_interval_s = number_value("sleep.oyasumivr.poll_interval_s")

      root.sources = root.sources.dup
      root.sources[WinNotification::SOURCE_ID] = JSON.parse({
        "enabled"             => checked?("sources.windows.enabled"),
        "polling_interval_ms" => number_value("sources.windows.polling_interval_ms"),
      }.to_json)
      # 取得先は下書きのものを引き継ぎ、切り替えを画面に出しているときだけ選択で置き換える。
      status = ServiceStatus::Settings.from_section(@draft.source(ServiceStatus::SOURCE_ID))
      collect_service_status(status, show_feed_environment?)
      root.sources[ServiceStatus::SOURCE_ID] = JSON.parse(status.to_json)

      collect_health(root, errors)

      root.sinks = root.sinks.dup
      root.sinks[XSOverlay::SINK_ID] = JSON.parse({
        "enabled"          => checked?("sinks.xsoverlay.enabled"),
        "transport"        => selected("sinks.xsoverlay.transport", TRANSPORTS),
        "websocket_port"   => number_value("sinks.xsoverlay.websocket_port"),
        "udp_port"         => number_value("sinks.xsoverlay.udp_port"),
        "destination"      => selected("sinks.xsoverlay.destination", DESTINATIONS),
        "host"             => trimmed("sinks.xsoverlay.host"),
        "frame_host"       => trimmed("sinks.xsoverlay.frame_host"),
        "frame_relay_port" => number_value("sinks.xsoverlay.frame_relay_port"),
        "frame_token"      => trimmed("sinks.xsoverlay.frame_token"),
      }.to_json)

      root.rules = collect_notification(root.defaults, root.filter, errors)

      # steamvr のセクションはアプリが書き込む記録である。保存の直前に最新のものへ差し替える。
      root.steamvr = ::Config::SteamVRSection.from_json(@config.current.steamvr.to_json)

      return {nil, errors} unless errors.empty?
      {root, errors}
    end

    # システムヘルスのセクションを組み立てる。画面に無い項目は下書きのものを引き継ぐ。
    # 入力が下書きと同じ内容なら、セクションには触らない。
    private def collect_health(root : ::Config::Root, errors : Array(String)) : Nil
      section = @draft.source(SystemHealth::SOURCE_ID)
      before = SystemHealth::Settings.from_section(section).to_json
      health = SystemHealth::Settings.from_section(section)
      health.enabled = checked?(HEALTH_ENABLED_KEY)
      health.polling_interval_s = number_value("sources.system_health.polling_interval_s")
      SystemHealth::RULES.each do |definition|
        key = "health.#{definition.id}"
        form = SystemHealth::AlertForm.new(
          enabled: checked?("#{key}.enabled"),
          threshold: text("#{key}.threshold"),
          clear_threshold: text("#{key}.clear_threshold"),
          secondary_threshold: text("#{key}.secondary_threshold"),
          for_s: number_value("#{key}.for_s"),
          cooldown_s: number_value("#{key}.cooldown_s"),
          notify_clear: checked?("#{key}.notify_clear"),
        )
        previous = health.alerts[definition.id]?
        alert = form.to_settings(definition, previous, health_rule_label(definition.id), errors)
        health.alerts[definition.id] = alert unless previous.nil? && alert.empty?
      end
      return if health.to_json == before

      root.sources[SystemHealth::SOURCE_ID] = JSON.parse(health.to_json)
    end
  end
end
