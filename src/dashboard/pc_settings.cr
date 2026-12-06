require "json"
require "../config/models"
require "./models"

module Dashboard
  # 設定ファイルに残らない、いまの状態。トレイのメニューから切り替えるものである。
  record PcRuntime,
    # 中継しているか（一時停止していないか）。
    relaying : Bool,
    # 睡眠中のため中継を止めているか。
    sleeping : Bool

  # ダッシュボードの設定画面に並べるタブと項目。PC 版が使う。
  #
  # 構成は設定ウィンドウ（runtime/settings_window.cr）に合わせてある。
  # タブの名前と順番、タブの中の枠（見出し）、項目の名前と順番は、設定ウィンドウと同じ文言を同じ順に並べる。
  # 並べるのは、レーザーで操作できる項目（チェック、選択、数値）だけである。
  # 文字を打つ項目（ホスト名、共有トークン、件名のテンプレート、アプリ別ルール）は置けないので、設定ウィンドウで変える。
  # そのため「アプリ別ルール」「SteamVR」「情報」のタブは、置ける項目が無く、出していない。
  #
  # 項目の名前は、設定ファイルの中の場所を "." でつないだものにする。
  # 値は、設定ファイルと同じ形の JSON（通知元と通知先は既定値を埋めたもの）から読む。
  module PcSettings
    # 設定ファイルに残らない 2 つ。設定ウィンドウには無く、トレイのメニューにある操作である。
    RELAYING = "runtime.relaying"
    SLEEPING = "runtime.sleeping"

    # 既定の通知設定の「簡単設定」。値は 4 つの係数の組で、候補の名前から引く。
    DYNAMIC_PRESET = "defaults.dynamic_timeout"
    PRESET_CUSTOM  = "custom"

    enum Type
      Heading
      # 設定ファイルに残らない入と切。
      Runtime
      Bool
      Choice
      Int
      Float
      # "HH:MM" の時刻。
      Time
      Preset
    end

    # 項目 1 つの定義。label は文言のキーで、"settings." か "dashboard." で始まらなければそのまま出す。
    # choice は候補の文言のキーの前半で、空なら候補の値をそのまま出す。
    record Item, key : String, label : String, type : Type,
      options : Array(String) = [] of String, choice : String = "",
      min : Float64 = 0.0, max : Float64 = 0.0, step : Float64 = 1.0

    record Tab, key : String, label : String, items : Array(Item)

    private def self.heading(label : String) : Item
      Item.new("", label, Type::Heading)
    end

    private def self.bool(key : String, label : String) : Item
      Item.new(key, label, Type::Bool)
    end

    private def self.choice(key : String, label : String, options : Array(String), choice : String = "") : Item
      Item.new(key, label, Type::Choice, options: options, choice: choice)
    end

    private def self.int(key : String, label : String, range : Range(Int32, Int32), step : Int32 = 1) : Item
      Item.new(key, label, Type::Int, min: range.begin.to_f, max: range.end.to_f, step: step.to_f)
    end

    private def self.float(key : String, label : String, min : Float64, max : Float64, step : Float64) : Item
      Item.new(key, label, Type::Float, min: min, max: max, step: step)
    end

    # 時刻を 1 回押して動かす幅（分）。
    TIME_STEP = 30

    TABS = [
      Tab.new("general", "settings.tab.general", [
        Item.new(RELAYING, "dashboard.settings.pc.relaying", Type::Runtime),
        choice("log_level", "settings.general.log_level", %w[trace debug info notice warn error fatal none]),
        choice("language", "settings.general.language", %w[auto ja en]),
        heading("settings.general.update_group"),
        bool("update.check_enabled", "settings.general.update_check"),
        choice("update.channel", "settings.general.update_channel", %w[stable test], "settings.choice.update_channel"),
      ]),
      Tab.new("sleep", "settings.tab.sleep", [
        heading("settings.sleep.schedule_group"),
        bool("sleep.schedule.enabled", "settings.sleep.schedule_enabled"),
        Item.new("sleep.schedule.start", "settings.sleep.schedule_start", Type::Time),
        Item.new("sleep.schedule.end", "settings.sleep.schedule_end", Type::Time),
        heading("settings.sleep.manual_group"),
        Item.new(SLEEPING, "dashboard.settings.pc.sleeping", Type::Runtime),
        int("sleep.manual_duration_h", "settings.sleep.manual_duration", 1..24),
        heading("OyasumiVR"),
        bool("sleep.oyasumivr.enabled", "settings.sleep.oyasumivr_enabled"),
        int("sleep.oyasumivr.poll_interval_s", "settings.sleep.oyasumivr_interval", 1..60),
      ]),
      Tab.new("sources", "settings.tab.sources", [
        heading("settings.sources.windows_group"),
        bool("sources.windows.enabled", "settings.sources.enable"),
        int("sources.windows.polling_interval_ms", "settings.sources.polling_interval", 100..5000, 100),
        heading("settings.sources.system_health_group"),
        bool("sources.system_health.enabled", "settings.sources.enable"),
        heading("settings.sources.service_status_group"),
        bool("sources.service_status.enabled", "settings.sources.enable"),
        int("sources.service_status.polling_interval_s", "settings.sources.service_status_interval", 30..3600, 30),
      ]),
      Tab.new("health", "settings.tab.health", [
        bool("sources.system_health.enabled", "settings.sources.enable"),
        int("sources.system_health.polling_interval_s", "settings.health.interval", 1..60),
      ]),
      Tab.new("sinks", "settings.tab.sinks", [
        heading("XSOverlay"),
        bool("sinks.xsoverlay.enabled", "settings.sinks.enable"),
        choice("sinks.xsoverlay.destination", "settings.sinks.destination", %w[auto pc frame], "dashboard.settings.destination"),
        choice("sinks.xsoverlay.transport", "settings.sinks.transport", %w[websocket udp], "settings.choice.transport"),
      ]),
      Tab.new("defaults", "settings.tab.defaults", [
        choice("defaults.timeout_mode", "settings.defaults.timeout_mode", %w[dynamic fixed], "settings.choice.timeout_mode"),
        float("defaults.timeout", "settings.defaults.timeout", 0.5, 60.0, 0.5),
        Item.new(DYNAMIC_PRESET, "settings.defaults.dynamic_preset", Type::Preset,
          options: ::Config::DynamicTimeout::PRESET_NAMES, choice: "settings.choice.dynamic_preset"),
        int("defaults.max_body_length", "settings.defaults.max_body_length", ::Config::MAX_BODY_LENGTH_RANGE, 50),
        float("defaults.opacity", "settings.defaults.opacity", 0.0, 1.0, 0.05),
        float("defaults.volume", "settings.defaults.volume", 0.0, 1.0, 0.05),
      ]),
    ]

    # 設定画面に並べるタブを返す。tree に値の無い項目は出さない。
    def self.tabs(tree : JSON::Any, runtime : PcRuntime, translate : Proc(String, Hash(String, String), String)) : Array(SettingsTab)
      t = ->(key : String) { translate.call(key, {} of String => String) }
      TABS.map do |tab|
        SettingsTab.new(tab.key, t.call(tab.label), tab.items.compact_map { |item| setting(item, tree, runtime, t) })
      end
    end

    # 押された変更から、書き換える場所（設定ファイルの中の場所）と新しい値を求める。
    # 設定ファイルに残らない項目、知らない項目、値の変わらない操作では nil を返す。
    def self.change(tree : JSON::Any, key : String, direction : Int32) : {Array(String), JSON::Any}?
      item = TABS.each.flat_map(&.items.each).find { |candidate| candidate.key == key && !candidate.type.heading? }
      return nil unless item

      current = lookup(tree, key)
      return nil unless current

      updated = changed(item, current, direction)
      return nil if updated.nil? || updated == current
      {path(key), updated}
    end

    def self.path(key : String) : Array(String)
      key.split('.')
    end

    # 項目の値を読む。途中のセクションが無ければ nil を返す。
    private def self.lookup(tree : JSON::Any, key : String) : JSON::Any?
      path(key).reduce(tree.as(JSON::Any?)) { |node, name| node.try(&.as_h?).try(&.[name]?) }
    end

    private def self.label(item : Item, t : String -> String) : String
      item.label.starts_with?("settings.") || item.label.starts_with?("dashboard.") ? t.call(item.label) : item.label
    end

    private def self.toggle(item : Item, on : Bool, t : String -> String) : Setting
      Setting.new(item.key, label(item, t), SettingKind::Toggle, t.call("dashboard.settings.#{on ? "on" : "off"}"), on)
    end

    private def self.setting(item : Item, tree : JSON::Any, runtime : PcRuntime, t : String -> String) : Setting?
      case item.type
      in .heading? then return Setting.new("", label(item, t), SettingKind::Heading, "")
      in .runtime? then return toggle(item, item.key == RELAYING ? runtime.relaying : runtime.sleeping, t)
      in .bool?, .choice?, .int?, .float?, .time?, .preset?
      end

      value = lookup(tree, item.key)
      return nil unless value

      case item.type
      when .bool?
        on = value.as_bool?
        on.nil? ? nil : toggle(item, on, t)
      when .choice?
        value.as_s?.try { |name| Setting.new(item.key, label(item, t), SettingKind::Choice, option_label(item, name, t)) }
      when .preset?
        Setting.new(item.key, label(item, t), SettingKind::Choice, option_label(item, preset_name(value), t))
      when .int?
        value.as_i?.try { |number| Setting.new(item.key, label(item, t), SettingKind::Stepper, number.to_s) }
      when .float?
        number(value).try { |number| Setting.new(item.key, label(item, t), SettingKind::Stepper, number.round(2).to_s) }
      when .time?
        value.as_s?.try { |time| Setting.new(item.key, label(item, t), SettingKind::Stepper, time) }
      end
    end

    private def self.option_label(item : Item, name : String, t : String -> String) : String
      item.choice.empty? ? name : t.call("#{item.choice}.#{name}")
    end

    private def self.number(value : JSON::Any) : Float64?
      value.as_f? || value.as_i?.try(&.to_f)
    end

    # 係数の組に合う候補の名前。どれにも合わなければ custom を返す。
    private def self.preset_name(value : JSON::Any) : String
      ::Config::DynamicTimeout.from_json(value.to_json).preset_name || PRESET_CUSTOM
    rescue JSON::Error
      PRESET_CUSTOM
    end

    private def self.changed(item : Item, current : JSON::Any, direction : Int32) : JSON::Any?
      case item.type
      in .heading?, .runtime? then nil
      in .bool?               then current.as_bool?.try { |on| JSON::Any.new(!on) }
      in .choice?             then current.as_s?.try { |name| JSON::Any.new(cycle(item.options, name, direction)) }
      in .preset?
        name = cycle(item.options, preset_name(current), direction)
        ::Config::DynamicTimeout.preset(name).try { |preset| JSON.parse(preset.to_json) }
      in .int?
        current.as_i?.try { |value| JSON::Any.new(step(value.to_f, item, direction).round.to_i64) }
      in .float?
        number(current).try { |value| JSON::Any.new(step(value, item, direction).round(2)) }
      in .time?
        current.as_s?.try { |value| shift_time(value, direction).try { |time| JSON::Any.new(time) } }
      end
    end

    # 候補を 1 つ動かす。端では反対の端へ回る。候補に無い値（custom など）からは、向きに応じて端の候補へ移る。
    private def self.cycle(options : Array(String), current : String, direction : Int32) : String
      index = options.index(current)
      return direction < 0 ? options.last : options.first unless index

      options[(index + (direction < 0 ? -1 : 1)) % options.size]
    end

    # 値を 1 段動かす。段の境目へ揃え、範囲の端では止める。
    private def self.step(value : Float64, item : Item, direction : Int32) : Float64
      return value if direction == 0

      # 境目にある値は、誤差で隣の段へ落ちないよう、わずかにずらしてから段を数える。
      epsilon = item.step * 1e-6
      moved = if direction > 0
                (((value + epsilon) / item.step).floor + 1) * item.step
              else
                (((value - epsilon) / item.step).ceil - 1) * item.step
              end
      moved.clamp(item.min, item.max)
    end

    # "HH:MM" を 30 分ずつ動かす。日付をまたいで回る。読めない時刻は動かさない。
    private def self.shift_time(value : String, direction : Int32) : String?
      match = value.match(/\A(\d{1,2}):(\d{2})\z/)
      return nil unless match
      return value if direction == 0

      minutes = match[1].to_i * 60 + match[2].to_i
      moved = if direction > 0
                (minutes // TIME_STEP + 1) * TIME_STEP
              else
                ((minutes - 1) // TIME_STEP) * TIME_STEP
              end
      moved %= 24 * 60
      "%02d:%02d" % {moved // 60, moved % 60}
    end
  end
end
