require "json"
require "../config/models"
require "../service_status/models"
require "./models"

module Dashboard
  # ダッシュボードの設定画面の、版に共通する部分。
  #
  # PC 版（pc_settings.cr）と Frame 版（frame_settings.cr）の設定画面は、同じ部品で行を作り、
  # 通知の扱いを決めるタブ（既定の通知設定、アプリ別ルール）を同じ内容で並べる。
  # ここには、その部品と共通のタブ、画面の値を持つ入れ物を置く。
  #
  # 画面の値は、行の名前をキーにした 4 つの入れ物（文字、チェック、選択、数値）に持つ。
  # 版ごとのクラスは、設定をこの入れ物へ流し込み（load）、保存のときに入れ物から設定を組み立てる（collect）。
  abstract class SettingsForm
    TIMEOUT_MODES   = %w[dynamic fixed]
    FILTER_MODES    = %w[blacklist whitelist]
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

    # 0.0〜1.0 の割合の目盛り。設定ウィンドウのスライダと同じく 0.01 刻みで持つ。
    SLIDER_SCALE = 100
    # 割合を 1 回押して動かす幅。細かい値は、値を押してキーボードで打つ。
    SLIDER_STEP = 5

    def initialize(@translate : Proc(String, Hash(String, String), String))
      @texts = {} of String => String
      @checks = {} of String => Bool
      @choices = {} of String => String
      @numbers = {} of String => Int32
      @rules = [] of ::Config::Rule
      @selected_rule = -1
      @observed = ""
      # 画面で何かを変えたか。変えていなければ、外で変わった設定をそのまま読み直す。
      @edited = false
      @message = ""
      @press = {} of String => Proc(Int32, Nil)
      @type = {} of String => Proc(String, Nil)
      @rows = [] of Setting
    end

    # 観測したアプリ。app_id からアプリ名を引く。アプリ別ルールの条件を選ぶ行に使う。
    private abstract def observed_apps : Hash(String, String)

    # URL を開けるか。Frame 版には、開いた先を見せるデスクトップが無い。
    private abstract def can_open_url? : Bool

    # URL を開く。
    private abstract def open_url(url : String) : Nil

    private def t(key : String, vars = {} of String => String) : String
      @translate.call(key, vars)
    end

    # キーボードで打った文字を受け取る。
    def input(key : String, text : String) : Nil
      handler = @type[key]?
      return unless handler

      @message = ""
      handler.call(text)
    end

    # 行が押された。下の帯のボタンは版ごとのクラスが先に受ける。
    private def press_row(key : String, direction : Int32) : Nil
      handler = @press[key]?
      return unless handler

      @message = ""
      handler.call(direction)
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

    # 長い文を、枠の中で送って読む欄。
    private def document(text : String) : Nil
      @rows << Setting.new("", text, SettingKind::Document)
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

    # 以降は、版に共通の枠とタブである。

    # 睡眠時の停止のうち、スケジュールと手動の枠。
    private def sleep_schedule_rows : Nil
      heading(t("settings.sleep.schedule_group"))
      check("sleep.schedule.enabled", t("settings.sleep.schedule_enabled"))
      entry("sleep.schedule.start", t("settings.sleep.schedule_start"))
      entry("sleep.schedule.end", t("settings.sleep.schedule_end"))
      note(t("settings.sleep.schedule_note"))

      heading(t("settings.sleep.manual_group"))
      spin("sleep.manual_duration_h", t("settings.sleep.manual_duration"), 1, 24)
      note(t("settings.sleep.manual_note"))
    end

    private def load_sleep(schedule : ::Config::SleepSchedule, manual_duration_h : Int32) : Nil
      @checks["sleep.schedule.enabled"] = schedule.enabled
      @texts["sleep.schedule.start"] = schedule.start_time
      @texts["sleep.schedule.end"] = schedule.end_time
      @numbers["sleep.manual_duration_h"] = manual_duration_h
    end

    # スケジュールへ画面の値を入れ、手動のおやすみモードを続ける時間を返す。
    private def collect_sleep(schedule : ::Config::SleepSchedule) : Int32
      schedule.enabled = checked?("sleep.schedule.enabled")
      schedule.start_time = trimmed("sleep.schedule.start")
      schedule.end_time = trimmed("sleep.schedule.end")
      number_value("sleep.manual_duration_h")
    end

    # 外部サービスの障害検知の枠。show_feed は、取得先の切り替えを出すかを表す。
    private def service_status_rows(show_feed : Bool) : Nil
      heading(t("settings.sources.service_status_group"))
      note(t("settings.sources.service_status_beta_note"))
      check("sources.service_status.enabled", t("settings.sources.enable"))
      spin(
        "sources.service_status.polling_interval_s", t("settings.sources.service_status_interval"),
        ServiceStatus::Settings::POLLING_INTERVAL_RANGE, 30,
      )
      if show_feed
        choice(
          "sources.service_status.feed_environment", t("settings.sources.service_status_feed"),
          ServiceStatus::Settings::FEED_ENVIRONMENTS, "service_status_feed",
        )
      end
      note(t("settings.sources.service_status_services"))
      ServiceStatus::KNOWN_SERVICES.each do |id, name|
        check("sources.service_status.services.#{id}", name)
      end
      # URL を開けない版では、押しても何も起きないボタンを並べない。
      return unless can_open_url?

      button("open.service_status_page", t("settings.sources.service_status_open_page", {"url" => ServiceStatus::PAGE_URL})) do
        open_url(ServiceStatus::PAGE_URL)
      end
      button("open.service_status_repository", t("settings.about.open_repository", {"url" => ServiceStatus::REPOSITORY_URL})) do
        open_url(ServiceStatus::REPOSITORY_URL)
      end
    end

    private def load_service_status(status : ServiceStatus::Settings) : Nil
      @checks["sources.service_status.enabled"] = status.enabled
      @numbers["sources.service_status.polling_interval_s"] = status.polling_interval_s
      @choices["sources.service_status.feed_environment"] = status.feed_environment
      ServiceStatus::KNOWN_SERVICES.each_key do |id|
        @checks["sources.service_status.services.#{id}"] = status.service_enabled?(id)
      end
    end

    # 取得先は渡されたものを引き継ぎ、切り替えを画面に出しているときだけ選択で置き換える。
    private def collect_service_status(status : ServiceStatus::Settings, show_feed : Bool) : Nil
      if show_feed
        status.select_feed_environment(
          selected("sources.service_status.feed_environment", ServiceStatus::Settings::FEED_ENVIRONMENTS)
        )
      end
      status.enabled = checked?("sources.service_status.enabled")
      status.polling_interval_s = number_value("sources.service_status.polling_interval_s")
      status.services = ServiceStatus::KNOWN_SERVICES.keys.to_h do |id|
        {id, checked?("sources.service_status.services.#{id}")}
      end
    end

    # 既定の通知設定、フィルタ、アプリ別ルールを画面の値へ流し込む。
    private def load_notification(defaults : ::Config::Defaults, filter : ::Config::Filter, rules : Array(::Config::Rule)) : Nil
      @rules = rules.map { |rule| ::Config::Rule.from_json(rule.to_json) }
      @selected_rule = @rules.empty? ? -1 : 0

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

      @choices["filter.mode"] = filter.mode.to_s.downcase
      @texts["filter.apps"] = filter.apps.join("\n")
    end

    # 既定の通知設定とフィルタへ画面の値を入れ、アプリ別ルールの写しを返す。
    private def collect_notification(defaults : ::Config::Defaults, filter : ::Config::Filter, errors : Array(String)) : Array(::Config::Rule)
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

      filter.mode = ::Config::FilterMode.parse(selected("filter.mode", FILTER_MODES))
      filter.apps = text("filter.apps").lines.map(&.strip).reject(&.empty?)
      @rules.map { |rule| ::Config::Rule.from_json(rule.to_json) }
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
      apps = observed_apps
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
  end
end
