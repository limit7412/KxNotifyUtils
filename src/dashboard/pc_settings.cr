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
  class PcSettings
    Log = ::Log.for("dashboard")

    TIMEOUT_MODES   = %w[dynamic fixed]
    FILTER_MODES    = %w[blacklist whitelist]
    TRANSPORTS      = %w[websocket udp]
    DESTINATIONS    = %w[auto pc frame]
    LOG_LEVELS      = %w[trace debug info notice warn error fatal none]
    LANGUAGES       = %w[auto ja en]
    UPDATE_CHANNELS = %w[stable test]

    RULE_FIELDS            = %w[timeout_mode timeout max_body_length title_template icon opacity volume sound]
    DYNAMIC_TIMEOUT_FIELDS = %w[base reading_speed min max]
    DYNAMIC_PRESET_CUSTOM  = "custom"
    DYNAMIC_PRESETS        = ::Config::DynamicTimeout::PRESET_NAMES + [DYNAMIC_PRESET_CUSTOM]
    TRIMMED_RULE_FIELDS    = %w[timeout_mode timeout max_body_length opacity volume]
    RULE_OVERRIDE_ROWS     = RULE_FIELDS + DYNAMIC_TIMEOUT_FIELDS.map { |field| "dynamic_timeout.#{field}" }
    RULE_FIELD_LABEL_KEYS  = {
      "timeout_mode"                  => "settings.rules.field.timeout_mode",
      "timeout"                       => "settings.defaults.timeout",
      "max_body_length"               => "settings.defaults.max_body_length",
      "title_template"                => "settings.defaults.title_template",
      "icon"                          => "settings.defaults.icon",
      "opacity"                       => "settings.defaults.opacity",
      "volume"                        => "settings.defaults.volume",
      "sound"                         => "settings.defaults.sound",
      "dynamic_timeout.base"          => "settings.defaults.dynamic_base",
      "dynamic_timeout.reading_speed" => "settings.defaults.dynamic_reading_speed",
      "dynamic_timeout.min"           => "settings.defaults.dynamic_min",
      "dynamic_timeout.max"           => "settings.defaults.dynamic_max",
    }

    REPOSITORY_URL = "https://github.com/limit7412/KxNotifyUtils"

    # 0.0〜1.0 の割合の目盛り。設定ウィンドウのスライダと同じく 0.01 刻みで持つ。
    SLIDER_SCALE = 100
    # 割合を 1 回押して動かす幅。細かい値は、値を押してキーボードで打つ。
    SLIDER_STEP = 5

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
      @base = @config.current
      @draft = @base.dup_snapshot
      @texts = {} of String => String
      @checks = {} of String => Bool
      @choices = {} of String => String
      @numbers = {} of String => Int32
      @rules = [] of ::Config::Rule
      @selected_rule = -1
      @observed = ""
      @health_page = HEALTH_OVERVIEW
      # 画面で何かを変えたか。変えていなければ、外で変わった設定をそのまま読み直す。
      @edited = false
      @message = ""
      @external = false
      @press = {} of String => Proc(Int32, Nil)
      @type = {} of String => Proc(String, Nil)
      @rows = [] of Setting
      reset_draft
    end

    private def t(key : String, vars = {} of String => String) : String
      @translate.call(key, vars)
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
      else
        handler = @press[key]?
        return unless handler

        @message = ""
        handler.call(direction)
      end
    end

    # キーボードで打った文字を受け取る。
    def input(key : String, text : String) : Nil
      handler = @type[key]?
      return unless handler

      @message = ""
      handler.call(text)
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
      @rules = @draft.rules.map { |rule| ::Config::Rule.from_json(rule.to_json) }
      @selected_rule = @rules.empty? ? -1 : 0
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

    # 下の帯は 1 行しか出せない。最初の誤りを出し、残りは件数で知らせる。
    private def failure(title : String, errors : Array(String)) : String
      first = errors.first? || ""
      rest = errors.size > 1 ? t("dashboard.settings.more_errors", {"count" => (errors.size - 1).to_s}) : ""
      "#{t(title)}: #{first.lines.first? || ""}#{rest}"
    end

    private def touch : Nil
      @edited = true
    end

    # 以降は行を作る小道具である。作った行は、いま組み立てているタブへ入る。

    private def tab(key : String, label : String, &) : SettingsTab
      @rows = [] of Setting
      yield
      SettingsTab.new(key, label, @rows)
    end

    private def heading(label : String) : Nil
      @rows << Setting.new("", label, SettingKind::Heading)
    end

    private def note(text : String) : Nil
      @rows << Setting.new("", text, SettingKind::Note)
    end

    private def check(key : String, label : String) : Nil
      @rows << Setting.new(key, label, SettingKind::Toggle, on: @checks[key]? || false)
      @press[key] = ->(_direction : Int32) do
        @checks[key] = !(@checks[key]? || false)
        touch
      end
    end

    # 候補から選ぶ行。group があれば、候補の文言を辞書から引く。押せない行は、いまの値だけを出す。
    private def choice(
      key : String, label : String, items : Array(String), group : String? = nil,
      enabled : Bool = true, on_change : Proc(Nil)? = nil,
    ) : Nil
      current = @choices[key]? || items.first
      shown = group ? t("settings.choice.#{group}.#{current}") : current
      unless enabled
        @rows << Setting.new(key, label, SettingKind::Text, value: shown)
        return
      end

      @rows << Setting.new(key, label, SettingKind::Choice, value: shown)
      @press[key] = ->(direction : Int32) do
        index = items.index(@choices[key]? || items.first) || 0
        @choices[key] = items[(index + (direction.zero? ? 1 : direction)) % items.size]
        touch
        on_change.try(&.call)
      end
    end

    # 整数の行。左右のボタンで動かすほか、値を押すとキーボードで打てる。
    private def spin(key : String, label : String, min : Int32, max : Int32, step : Int32 = 1) : Nil
      value = @numbers[key]? || min
      @rows << Setting.new(key, label, SettingKind::Stepper, value: value.to_s, edit: value.to_s)
      @press[key] = ->(direction : Int32) do
        @numbers[key] = ((@numbers[key]? || min) + direction * step).clamp(min, max)
        touch
      end
      @type[key] = ->(text : String) do
        typed = text.strip.to_i?
        if typed
          @numbers[key] = typed.clamp(min, max)
          touch
        else
          @message = t("dashboard.settings.not_integer", {"label" => label, "value" => text})
        end
      end
    end

    private def spin(key : String, label : String, range : Range(Int32, Int32), step : Int32 = 1) : Nil
      spin(key, label, range.begin, range.end, step)
    end

    # 0.0〜1.0 の割合の行。設定ウィンドウのスライダにあたる。
    private def slider(key : String, label : String) : Nil
      shown = sprintf("%.2f", (@numbers[key]? || 0).to_f / SLIDER_SCALE)
      @rows << Setting.new(key, label, SettingKind::Stepper, value: shown, edit: shown)
      @press[key] = ->(direction : Int32) do
        @numbers[key] = ((@numbers[key]? || 0) + direction * SLIDER_STEP).clamp(0, SLIDER_SCALE)
        touch
      end
      @type[key] = ->(text : String) do
        typed = text.strip.to_f64?
        if typed && typed.finite?
          @numbers[key] = (typed * SLIDER_SCALE).round.to_i.clamp(0, SLIDER_SCALE)
          touch
        else
          @message = t("dashboard.settings.not_number", {"label" => label, "value" => text})
        end
      end
    end

    # 文字を打つ行。numeric なら、数値として読めない入力は受け取らずに知らせる。
    # blank は、numeric の欄を空にしてよいかを表す。
    private def entry(
      key : String, label : String, enabled : Bool = true, numeric : Bool = false, blank : Bool = false,
      multiline : Bool = false,
    ) : Nil
      value = @texts[key]? || ""
      @rows << Setting.new(key, label, SettingKind::Text, value: value, edit: enabled ? value : nil, multiline: multiline)
      return unless enabled

      @type[key] = ->(text : String) do
        if numeric && !(blank && text.strip.empty?) && !finite?(text)
          @message = t("dashboard.settings.not_number", {"label" => label, "value" => text})
        else
          @texts[key] = text
          touch
        end
      end
    end

    private def finite?(text : String) : Bool
      text.strip.to_f64?.try(&.finite?) || false
    end

    private def button(key : String, label : String, enabled : Bool = true, &block : -> Nil) : Nil
      @rows << Setting.new(key, label, SettingKind::Button, on: enabled)
      @press[key] = ->(_direction : Int32) { block.call } if enabled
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
      heading(t("settings.sleep.schedule_group"))
      check("sleep.schedule.enabled", t("settings.sleep.schedule_enabled"))
      entry("sleep.schedule.start", t("settings.sleep.schedule_start"))
      entry("sleep.schedule.end", t("settings.sleep.schedule_end"))
      note(t("settings.sleep.schedule_note"))

      heading(t("settings.sleep.manual_group"))
      spin("sleep.manual_duration_h", t("settings.sleep.manual_duration"), 1, 24)
      note(t("settings.sleep.manual_note"))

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

      heading(t("settings.sources.service_status_group"))
      note(t("settings.sources.service_status_beta_note"))
      check("sources.service_status.enabled", t("settings.sources.enable"))
      spin(
        "sources.service_status.polling_interval_s", t("settings.sources.service_status_interval"),
        ServiceStatus::Settings::POLLING_INTERVAL_RANGE, 30,
      )
      if show_feed_environment?
        choice(
          "sources.service_status.feed_environment", t("settings.sources.service_status_feed"),
          ServiceStatus::Settings::FEED_ENVIRONMENTS, "service_status_feed",
        )
      end
      note(t("settings.sources.service_status_services"))
      ServiceStatus::KNOWN_SERVICES.each do |id, name|
        check("sources.service_status.services.#{id}", name)
      end
      button("open.service_status_page", t("settings.sources.service_status_open_page", {"url" => ServiceStatus::PAGE_URL})) do
        @hooks.on_open_url.call(ServiceStatus::PAGE_URL)
      end
      button("open.service_status_repository", t("settings.about.open_repository", {"url" => ServiceStatus::REPOSITORY_URL})) do
        @hooks.on_open_url.call(ServiceStatus::REPOSITORY_URL)
      end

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
      button("open.frame_install", t("tray.menu.frame_install")) { @hooks.on_open_frame_install.call }
      note(t("settings.sinks.frame_install_note"))
    end

    private def defaults_tab : Nil
      # 使わないほうの欄は打てなくする。係数は、簡単設定でカスタムを選んだときだけ打てる。
      dynamic = @choices["defaults.timeout_mode"]? == "dynamic"
      custom = @choices["defaults.dynamic_preset"]? == DYNAMIC_PRESET_CUSTOM

      choice("defaults.timeout_mode", t("settings.defaults.timeout_mode"), TIMEOUT_MODES, "timeout_mode")
      entry("defaults.timeout", t("settings.defaults.timeout"), enabled: !dynamic, numeric: true)
      choice(
        "defaults.dynamic_preset", t("settings.defaults.dynamic_preset"), DYNAMIC_PRESETS, "dynamic_preset",
        enabled: dynamic, on_change: -> { apply_dynamic_preset },
      )
      entry("defaults.dynamic_timeout.base", t("settings.defaults.dynamic_base"), enabled: dynamic && custom, numeric: true)
      entry(
        "defaults.dynamic_timeout.reading_speed", t("settings.defaults.dynamic_reading_speed"),
        enabled: dynamic && custom, numeric: true,
      )
      entry("defaults.dynamic_timeout.min", t("settings.defaults.dynamic_min"), enabled: dynamic && custom, numeric: true)
      entry("defaults.dynamic_timeout.max", t("settings.defaults.dynamic_max"), enabled: dynamic && custom, numeric: true)
      spin("defaults.max_body_length", t("settings.defaults.max_body_length"), ::Config::MAX_BODY_LENGTH_RANGE, 10)
      entry("defaults.title_template", t("settings.defaults.title_template"))
      entry("defaults.icon", t("settings.defaults.icon"))
      slider("defaults.opacity", t("settings.defaults.opacity"))
      slider("defaults.volume", t("settings.defaults.volume"))
      entry("defaults.sound", t("settings.defaults.sound"))
      note(t("settings.defaults.note"))
    end

    # 簡単設定で選んだプリセットの係数を欄へ入れる。カスタムでは何も書かず、直前の係数を残す。
    private def apply_dynamic_preset : Nil
      preset = ::Config::DynamicTimeout.preset(@choices["defaults.dynamic_preset"]? || "")
      preset.try do |values|
        @texts["defaults.dynamic_timeout.base"] = values.base.to_s
        @texts["defaults.dynamic_timeout.reading_speed"] = values.reading_speed.to_s
        @texts["defaults.dynamic_timeout.min"] = values.min.to_s
        @texts["defaults.dynamic_timeout.max"] = values.max.to_s
      end
    end

    private def rules_tab : Nil
      heading(t("settings.rules.list_label"))
      rule_selector
      button("rule.add", t("settings.rules.add")) { add_rule }
      button("rule.remove", t("settings.rules.remove"), enabled: !current_rule.nil?) { remove_rule }
      button("rule.move_up", t("settings.rules.move_up"), enabled: @selected_rule > 0) { move_rule(-1) }
      button("rule.move_down", t("settings.rules.move_down"), enabled: !current_rule.nil? && @selected_rule < @rules.size - 1) do
        move_rule(1)
      end
      observed_rows

      heading(t("settings.rules.filter_group"))
      choice("filter.mode", t("settings.rules.filter_mode"), FILTER_MODES, "filter_mode")
      entry("filter.apps", t("settings.rules.filter_apps"), multiline: true)

      heading(t("settings.rules.selected"))
      rule = current_rule
      unless rule
        note(t("dashboard.settings.pc.no_rule"))
        return
      end
      rule_form(rule)
    end

    # ルールの一覧にあたる行。前後へ送って、編集するルールを選ぶ。
    # 設定ウィンドウの一覧と同じく、順番、条件、上書きしている項目の数を出す。
    private def rule_selector : Nil
      rule = current_rule
      shown = if rule
                app = rule.match_app_id.empty? ? t("settings.rules.unset") : rule.match_app_id
                overrides = RULE_OVERRIDE_ROWS.count { |field| !rule_field(rule, field).nil? }
                t("dashboard.settings.pc.rule_summary", {
                  "index" => (@selected_rule + 1).to_s, "count" => @rules.size.to_s,
                  "app" => app, "overrides" => overrides.to_s,
                })
              else
                t("dashboard.settings.pc.no_rule")
              end
      @rows << Setting.new("rule.select", t("dashboard.settings.pc.rule_select"), SettingKind::Choice, value: shown)
      @press["rule.select"] = ->(direction : Int32) do
        unless @rules.empty?
          @selected_rule = (@selected_rule + (direction.zero? ? 1 : direction)) % @rules.size
        end
      end
    end

    private def observed_rows : Nil
      apps = @hooks.observed_apps.call
      ids = apps.keys.sort!
      @observed = ids.first? || "" unless ids.includes?(@observed)
      shown = @observed.empty? ? t("dashboard.settings.pc.no_observed") : "#{@observed} (#{apps[@observed]?})"
      if ids.empty?
        @rows << Setting.new("rule.observed", t("settings.rules.observed"), SettingKind::Text, value: shown)
      else
        @rows << Setting.new("rule.observed", t("settings.rules.observed"), SettingKind::Choice, value: shown)
        @press["rule.observed"] = ->(direction : Int32) do
          index = ids.index(@observed) || 0
          @observed = ids[(index + (direction.zero? ? 1 : direction)) % ids.size]
        end
      end
      button("rule.apply_observed", t("settings.rules.apply_observed"), enabled: !ids.empty? && !current_rule.nil?) do
        current_rule.try do |rule|
          rule.match_app_id = @observed
          touch
        end
      end
    end

    private def rule_form(rule : ::Config::Rule) : Nil
      @rows << Setting.new(
        "rule.match_app_id", t("settings.rules.match_app_id"), SettingKind::Text,
        value: rule.match_app_id, edit: rule.match_app_id,
      )
      @type["rule.match_app_id"] = ->(text : String) do
        rule.match_app_id = text.strip
        touch
      end

      note(t("settings.rules.inherit_note"))
      RULE_OVERRIDE_ROWS.each do |field|
        key = "rule.#{field}"
        value = rule_field(rule, field)
        label = RULE_FIELD_LABEL_KEYS[field]?.try { |name| t(name) } || field
        @rows << Setting.new(key, label, SettingKind::Optional, value: value || "", on: !value.nil?, edit: value)
        @press[key] = ->(_direction : Int32) do
          # 上書きを入れるときは、既定の通知設定のいまの値から始める。空のままでは数値の項目を保存できない。
          assign(rule, field, rule_field(rule, field).nil? ? default_field(field) : nil)
          touch
        end
        @type[key] = ->(text : String) do
          errors = [] of String
          raw = TRIMMED_RULE_FIELDS.includes?(field) || field.starts_with?("dynamic_timeout.") ? text.strip : text
          trial = ::Config::Rule.from_json(rule.to_json)
          assign(trial, field, raw, errors)
          if errors.empty?
            assign(rule, field, raw)
            touch
          else
            @message = errors.first
          end
        end
      end
    end

    private def current_rule : ::Config::Rule?
      return nil if @selected_rule < 0 || @selected_rule >= @rules.size
      @rules[@selected_rule]
    end

    private def add_rule : Nil
      @rules << ::Config::Rule.new("")
      @selected_rule = @rules.size - 1
      touch
    end

    private def remove_rule : Nil
      return unless current_rule
      @rules.delete_at(@selected_rule)
      @selected_rule = @rules.empty? ? -1 : Math.min(@selected_rule, @rules.size - 1)
      touch
    end

    # 先に当たったルールが使われるので、並び順そのものが設定の意味を持つ。
    private def move_rule(offset : Int32) : Nil
      target = @selected_rule + offset
      return if @selected_rule < 0 || target < 0 || target >= @rules.size

      @rules.swap(@selected_rule, target)
      @selected_rule = target
      touch
    end

    private def rule_field(rule : ::Config::Rule, field : String) : String?
      case field
      when "timeout_mode"    then rule.timeout_mode.try(&.to_s.downcase)
      when "timeout"         then rule.timeout.try(&.to_s)
      when "max_body_length" then rule.max_body_length.try(&.to_s)
      when "title_template"  then rule.title_template
      when "icon"            then rule.icon
      when "opacity"         then rule.opacity.try(&.to_s)
      when "volume"          then rule.volume.try(&.to_s)
      when "sound"           then rule.sound
      when .starts_with?("dynamic_timeout.")
        rule.dynamic_timeout.try do |dynamic|
          case field.lchop("dynamic_timeout.")
          when "base"          then dynamic.base.try(&.to_s)
          when "reading_speed" then dynamic.reading_speed.try(&.to_s)
          when "min"           then dynamic.min.try(&.to_s)
          when "max"           then dynamic.max.try(&.to_s)
          end
        end
      end
    end

    # 既定の通知設定の、いま画面にある値。上書きを入れるときの最初の値に使う。
    private def default_field(field : String) : String
      case field
      when "timeout_mode"    then @choices["defaults.timeout_mode"]? || TIMEOUT_MODES.first
      when "max_body_length" then (@numbers["defaults.max_body_length"]? || 0).to_s
      when "opacity", "volume"
        ((@numbers["defaults.#{field}"]? || 0).to_f / SLIDER_SCALE).to_s
      else
        text = @texts["defaults.#{field}"]? || ""
        # 既定の欄が読めない数値のままでも、上書きは有効な値から始める。
        numeric_field?(field) && !finite?(text) ? "1.0" : text
      end
    end

    private def numeric_field?(field : String) : Bool
      field == "timeout" || field.starts_with?("dynamic_timeout.")
    end

    # 文字列をルールの項目へ入れる。nil は上書きをやめることを表す。読めない入力は errors に残す。
    private def assign(rule : ::Config::Rule, field : String, value : String?, errors : Array(String)? = nil) : Nil
      case field
      when "timeout_mode"
        rule.timeout_mode = value.try do |raw|
          mode = ::Config::TimeoutMode.parse?(raw)
          errors << "ルールの timeout_mode は #{TIMEOUT_MODES.join(" / ")} のいずれかで指定する" if mode.nil? && errors
          mode
        end
      when "timeout"         then rule.timeout = rule_float(value, field, errors)
      when "max_body_length" then rule.max_body_length = rule_integer(value, field, errors)
      when "title_template"  then rule.title_template = value
      when "icon"            then rule.icon = value
      when "opacity"         then rule.opacity = rule_float(value, field, errors)
      when "volume"          then rule.volume = rule_float(value, field, errors)
      when "sound"           then rule.sound = value
      when .starts_with?("dynamic_timeout.")
        before = rule.dynamic_timeout || ::Config::DynamicTimeoutOverride.new
        number = rule_float(value, field, errors)
        part = field.lchop("dynamic_timeout.")
        override = ::Config::DynamicTimeoutOverride.new(
          base: part == "base" ? number : before.base,
          reading_speed: part == "reading_speed" ? number : before.reading_speed,
          min: part == "min" ? number : before.min,
          max: part == "max" ? number : before.max,
        )
        rule.dynamic_timeout = override.empty? ? nil : override
      end
    end

    private def rule_float(value : String?, field : String, errors : Array(String)?) : Float64?
      value.try do |raw|
        parsed = raw.to_f64?
        if parsed.nil? || !parsed.finite?
          errors << "ルールの #{field} には有限の数値を入れる: #{raw}" if errors
          next nil
        end
        parsed
      end
    end

    private def rule_integer(value : String?, field : String, errors : Array(String)?) : Int32?
      value.try do |raw|
        parsed = raw.to_i32?
        errors << "ルールの #{field} に整数以外が入っている: #{raw}" if parsed.nil? && errors
        parsed
      end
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
      note(@licenses) unless @licenses.empty?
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
      @checks["sleep.schedule.enabled"] = @draft.sleep.schedule.enabled
      @texts["sleep.schedule.start"] = @draft.sleep.schedule.start_time
      @texts["sleep.schedule.end"] = @draft.sleep.schedule.end_time
      @numbers["sleep.manual_duration_h"] = @draft.sleep.manual_duration_h
      @checks["sleep.oyasumivr.enabled"] = @draft.sleep.oyasumivr.enabled
      @numbers["sleep.oyasumivr.poll_interval_s"] = @draft.sleep.oyasumivr.poll_interval_s

      windows = WinNotification::Settings.from_section(@draft.source(WinNotification::SOURCE_ID))
      @checks["sources.windows.enabled"] = windows.enabled
      @numbers["sources.windows.polling_interval_ms"] = windows.polling_interval_ms

      status = ServiceStatus::Settings.from_section(@draft.source(ServiceStatus::SOURCE_ID))
      @checks["sources.service_status.enabled"] = status.enabled
      @numbers["sources.service_status.polling_interval_s"] = status.polling_interval_s
      @choices["sources.service_status.feed_environment"] = status.feed_environment
      ServiceStatus::KNOWN_SERVICES.each_key do |id|
        @checks["sources.service_status.services.#{id}"] = status.service_enabled?(id)
      end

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

      defaults = @draft.defaults
      @choices["defaults.timeout_mode"] = defaults.timeout_mode.to_s.downcase
      @texts["defaults.timeout"] = defaults.timeout.to_s
      @texts["defaults.dynamic_timeout.base"] = defaults.dynamic_timeout.base.to_s
      @texts["defaults.dynamic_timeout.reading_speed"] = defaults.dynamic_timeout.reading_speed.to_s
      @texts["defaults.dynamic_timeout.min"] = defaults.dynamic_timeout.min.to_s
      @texts["defaults.dynamic_timeout.max"] = defaults.dynamic_timeout.max.to_s
      @choices["defaults.dynamic_preset"] = defaults.dynamic_timeout.preset_name || DYNAMIC_PRESET_CUSTOM
      @numbers["defaults.max_body_length"] = defaults.max_body_length
      @texts["defaults.title_template"] = defaults.title_template
      @texts["defaults.icon"] = defaults.icon
      @numbers["defaults.opacity"] = ratio(defaults.opacity)
      @numbers["defaults.volume"] = ratio(defaults.volume)
      @texts["defaults.sound"] = defaults.sound

      @choices["filter.mode"] = @draft.filter.mode.to_s.downcase
      @texts["filter.apps"] = @draft.filter.apps.join("\n")
    end

    private def ratio(value : Float64) : Int32
      (value * SLIDER_SCALE).round.to_i.clamp(0, SLIDER_SCALE)
    end

    private def checked?(key : String) : Bool
      @checks[key]? || false
    end

    private def text(key : String) : String
      @texts[key]? || ""
    end

    private def trimmed(key : String) : String
      text(key).strip
    end

    private def number_value(key : String) : Int32
      @numbers[key]? || 0
    end

    private def selected(key : String, items : Array(String)) : String
      value = @choices[key]?
      value && items.includes?(value) ? value : items.first
    end

    private def number(key : String, label : String, errors : Array(String)) : Float64
      raw = trimmed(key)
      value = raw.to_f64?
      return value if value && value.finite?
      errors << "#{label} には有限の数値を入れる: #{raw}"
      0.0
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
      root.sleep.schedule.enabled = checked?("sleep.schedule.enabled")
      root.sleep.schedule.start_time = trimmed("sleep.schedule.start")
      root.sleep.schedule.end_time = trimmed("sleep.schedule.end")
      root.sleep.manual_duration_h = number_value("sleep.manual_duration_h")
      root.sleep.oyasumivr.enabled = checked?("sleep.oyasumivr.enabled")
      root.sleep.oyasumivr.poll_interval_s = number_value("sleep.oyasumivr.poll_interval_s")

      root.sources = root.sources.dup
      root.sources[WinNotification::SOURCE_ID] = JSON.parse({
        "enabled"             => checked?("sources.windows.enabled"),
        "polling_interval_ms" => number_value("sources.windows.polling_interval_ms"),
      }.to_json)
      # 取得先は下書きのものを引き継ぎ、切り替えを画面に出しているときだけ選択で置き換える。
      status = ServiceStatus::Settings.from_section(@draft.source(ServiceStatus::SOURCE_ID))
      if show_feed_environment?
        status.select_feed_environment(
          selected("sources.service_status.feed_environment", ServiceStatus::Settings::FEED_ENVIRONMENTS)
        )
      end
      status.enabled = checked?("sources.service_status.enabled")
      status.polling_interval_s = number_value("sources.service_status.polling_interval_s")
      status.services = ServiceStatus::KNOWN_SERVICES.keys.to_h do |id|
        {id, checked?("sources.service_status.services.#{id}")}
      end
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

      defaults = root.defaults
      defaults.timeout_mode = ::Config::TimeoutMode.parse(selected("defaults.timeout_mode", TIMEOUT_MODES))
      defaults.timeout = number("defaults.timeout", "固定の表示時間", errors)
      defaults.dynamic_timeout = ::Config::DynamicTimeout.new(
        base: number("defaults.dynamic_timeout.base", "dynamic の基準", errors),
        reading_speed: number("defaults.dynamic_timeout.reading_speed", "dynamic の読字速度", errors),
        min: number("defaults.dynamic_timeout.min", "dynamic の下限", errors),
        max: number("defaults.dynamic_timeout.max", "dynamic の上限", errors),
      )
      defaults.max_body_length = number_value("defaults.max_body_length")
      defaults.title_template = text("defaults.title_template")
      defaults.icon = text("defaults.icon")
      defaults.opacity = number_value("defaults.opacity").to_f / SLIDER_SCALE
      defaults.volume = number_value("defaults.volume").to_f / SLIDER_SCALE
      defaults.sound = text("defaults.sound")

      root.filter.mode = ::Config::FilterMode.parse(selected("filter.mode", FILTER_MODES))
      root.filter.apps = text("filter.apps").lines.map(&.strip).reject(&.empty?)
      root.rules = @rules.map { |rule| ::Config::Rule.from_json(rule.to_json) }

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
