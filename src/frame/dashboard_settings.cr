require "../dashboard/models"
require "../update/models"
require "./config"

module Frame
  # ダッシュボードの設定画面に並べる項目と、その変え方。Frame 版が使う。
  #
  # Frame には設定ウィンドウが無く、これまでは設定ファイルを書き換えるしかなかった。
  # 押した値は下書き（DashboardDraft）へ入り、保存のボタンを押したときに書き出して反映する。PC 版と同じ流れである。
  # ここに並べるのは、ヘッドセットをかぶったまま変えたくなる項目だけである。
  # ポート、共有トークン、ログの細かさは置かない。押し間違えると PC 版からつながらなくなり、
  # 画面からは元へ戻す手がかりも得にくい。ダッシュボードそのものを切る項目も置かない。切ると画面から戻せない。
  module DashboardSettings
    RELAY_ENABLED    = "relay.enabled"
    RELAY_ADVERTISE  = "relay.advertise"
    BATTERY_ENABLED  = "battery.enabled"
    BATTERY_LOW      = "battery.low_percent"
    BATTERY_CRITICAL = "battery.critical_percent"
    SERVICE_STATUS   = "service_status.enabled"
    AUTO_UPDATE      = "update.auto_update"
    UPDATE_CHANNEL   = "update.channel"

    # 残量のしきい値を 1 回押して動かす幅。
    PERCENT_STEP = 5

    # 設定画面に並べるタブを返す。
    #
    # 構成は PC 版の設定ウィンドウに合わせてある。同じ種類の項目は同じ名前のタブへ置き、枠にあたる見出しでまとめる。
    # 「全般」には更新、「監視対象」には Frame 版が自分で出す通知元を置く。
    # 中継は PC 版に対応するタブが無いので、Frame 版だけのタブにする。
    def self.tabs(config : Config, translate : Proc(String, Hash(String, String), String)) : Array(Dashboard::SettingsTab)
      text = ->(key : String) { translate.call(key, {} of String => String) }
      t = ->(key : String) { text.call("dashboard.settings.#{key}") }
      heading = ->(label : String) { Dashboard::Setting.new("", label, Dashboard::SettingKind::Heading, "") }
      toggle = ->(key : String, label : String, on : Bool) do
        Dashboard::Setting.new(key, t.call(label), Dashboard::SettingKind::Toggle, t.call(on ? "on" : "off"), on)
      end
      percent = ->(key : String, label : String, value : Int32) do
        Dashboard::Setting.new(key, t.call(label), Dashboard::SettingKind::Stepper, "#{value}%", edit: value.to_s)
      end
      [
        Dashboard::SettingsTab.new("general", text.call("settings.tab.general"), [
          heading.call(text.call("settings.general.update_group")),
          toggle.call(AUTO_UPDATE, "frame.auto_update", config.update.auto_update),
          Dashboard::Setting.new(
            UPDATE_CHANNEL, text.call("settings.general.update_channel"), Dashboard::SettingKind::Choice,
            text.call("settings.choice.update_channel.#{config.update.channel}")),
        ]),
        Dashboard::SettingsTab.new("sources", text.call("settings.tab.sources"), [
          heading.call(t.call("frame.battery_group")),
          toggle.call(BATTERY_ENABLED, "frame.battery_enabled", config.battery.enabled),
          percent.call(BATTERY_LOW, "frame.battery_low", config.battery.low_percent),
          percent.call(BATTERY_CRITICAL, "frame.battery_critical", config.battery.critical_percent),
          heading.call(text.call("settings.sources.service_status_group")),
          toggle.call(SERVICE_STATUS, "frame.service_status", config.service_status.enabled),
        ]),
        Dashboard::SettingsTab.new("relay", t.call("frame.relay_tab"), [
          toggle.call(RELAY_ENABLED, "frame.relay_enabled", config.relay.enabled),
          toggle.call(RELAY_ADVERTISE, "frame.relay_advertise", config.relay.advertise),
        ]),
      ]
    end

    # 設定画面で変えられる項目の名前。
    KEYS = [AUTO_UPDATE, UPDATE_CHANNEL, BATTERY_ENABLED, BATTERY_LOW, BATTERY_CRITICAL, SERVICE_STATUS, RELAY_ENABLED, RELAY_ADVERTISE]

    # 項目を 1 つ変えた新しい設定を返す。元の設定は書き換えない。
    #
    # direction は -1（前、減らす）、0（切り替え）、1（次、増やす）である。
    # 知らない項目と、変えた結果が検証を通らないものは、元と同じ内容を返す。
    def self.apply(config : Config, key : String, direction : Int32) : Config
      copy = Config.from_json(config.to_json)
      case key
      when RELAY_ENABLED   then copy.relay.enabled = !copy.relay.enabled
      when RELAY_ADVERTISE then copy.relay.advertise = !copy.relay.advertise
      when BATTERY_ENABLED then copy.battery.enabled = !copy.battery.enabled
      when SERVICE_STATUS  then copy.service_status.enabled = !copy.service_status.enabled
      when AUTO_UPDATE     then copy.update.auto_update = !copy.update.auto_update
      when BATTERY_LOW
        # 2 回目の残量より上に保つ。同じか下にすると、1 回目の通知が出る前に 2 回目が出る。
        copy.battery.low_percent = step(copy.battery.low_percent, direction, copy.battery.critical_percent + 1, BatterySection::PERCENT_RANGE.end)
      when BATTERY_CRITICAL
        copy.battery.critical_percent = step(copy.battery.critical_percent, direction, BatterySection::PERCENT_RANGE.begin, copy.battery.low_percent - 1)
      when UPDATE_CHANNEL
        channels = ::Update::CHANNELS
        index = channels.index(copy.update.channel) || 0
        copy.update.channel = channels[(index + (direction < 0 ? -1 : 1)) % channels.size]
      else
        return config
      end
      copy.validate.empty? ? copy : config
    end

    # 残量のしきい値を、キーボードで打った値にした新しい設定を返す。元の設定は書き換えない。
    #
    # 範囲の外の値は端へ寄せる。数として読めない入力と、残量の項目でないものは nil を返す。
    def self.type(config : Config, key : String, text : String) : Config?
      value = text.strip.rchop('%').strip.to_i?
      return nil unless value

      copy = Config.from_json(config.to_json)
      case key
      when BATTERY_LOW
        copy.battery.low_percent = value.clamp(copy.battery.critical_percent + 1, BatterySection::PERCENT_RANGE.end)
      when BATTERY_CRITICAL
        copy.battery.critical_percent = value.clamp(BatterySection::PERCENT_RANGE.begin, copy.battery.low_percent - 1)
      else
        return nil
      end
      copy.validate.empty? ? copy : nil
    end

    # from の項目 1 つの値を to へ写した新しい設定を返す。知らない項目では to をそのまま返す。
    #
    # 設定ファイルへ書くときに使う。ファイルの内容へ、画面で変えた項目だけを載せる。
    def self.copy(from : Config, to : Config, key : String) : Config
      copy = Config.from_json(to.to_json)
      case key
      when RELAY_ENABLED    then copy.relay.enabled = from.relay.enabled
      when RELAY_ADVERTISE  then copy.relay.advertise = from.relay.advertise
      when BATTERY_ENABLED  then copy.battery.enabled = from.battery.enabled
      when BATTERY_LOW      then copy.battery.low_percent = from.battery.low_percent
      when BATTERY_CRITICAL then copy.battery.critical_percent = from.battery.critical_percent
      when SERVICE_STATUS   then copy.service_status.enabled = from.service_status.enabled
      when AUTO_UPDATE      then copy.update.auto_update = from.update.auto_update
      when UPDATE_CHANNEL   then copy.update.channel = from.update.channel
      else                       return to
      end
      copy
    end

    # 値を 1 段動かす。段の境目へ揃え、範囲の端では止める。
    private def self.step(value : Int32, direction : Int32, low : Int32, high : Int32) : Int32
      return value if direction == 0 || low > high

      moved = if direction > 0
                (value // PERCENT_STEP + 1) * PERCENT_STEP
              else
                ((value - 1) // PERCENT_STEP) * PERCENT_STEP
              end
      moved.clamp(low, high)
    end
  end

  # ダッシュボードの設定画面で編集している途中の設定。
  #
  # 押した値はここへ溜まるだけで、動作は変わらない。保存のボタンが押されたら、変えた項目を save へ渡す。
  # save は書き出して反映し、できなかったときは理由の文を返す。
  class DashboardDraft
    def initialize(
      @current : -> Config,
      @translate : Proc(String, Hash(String, String), String),
      @save : Proc(Config, Array(String), String?),
    )
      @draft = @current.call
      @keys = [] of String
      @message = ""
    end

    def tabs : Array(Dashboard::SettingsTab)
      # 編集していなければ、いまの設定を映す。
      @draft = @current.call if @keys.empty?
      DashboardSettings.tabs(@draft, @translate)
    end

    def bar : Dashboard::SettingsBar
      Dashboard::SettingsBar.new(
        message: @message,
        dirty: dirty?,
        buttons: [
          Dashboard::Setting.new(
            Dashboard::SETTINGS_SAVE, @translate.call("settings.footer.save", {} of String => String),
            Dashboard::SettingKind::Button, value: "primary", on: true),
        ],
      )
    end

    def dirty? : Bool
      !@keys.empty? && @draft.to_json != @current.call.to_json
    end

    def press(key : String, direction : Int32) : Nil
      case key
      when Dashboard::SETTINGS_SAVE    then save
      when Dashboard::SETTINGS_DISCARD then discard
      else
        @message = ""
        adopt(key, DashboardSettings.apply(@draft, key, direction))
      end
    end

    def input(key : String, text : String) : Nil
      @message = ""
      typed = DashboardSettings.type(@draft, key, text)
      if typed
        adopt(key, typed)
      else
        label = tabs.flat_map(&.settings).find { |setting| setting.key == key }.try(&.label) || key
        @message = @translate.call("dashboard.settings.not_integer", {"label" => label, "value" => text})
      end
    end

    private def adopt(key : String, updated : Config) : Nil
      return if updated.to_json == @draft.to_json

      @draft = updated
      @keys << key unless @keys.includes?(key)
    end

    private def discard : Nil
      @keys.clear
      @draft = @current.call
      @message = ""
    end

    private def save : Nil
      unless dirty?
        discard
        return
      end

      failure = @save.call(@draft, @keys.dup)
      if failure
        @message = failure
      else
        discard
        @message = @translate.call("settings.dialog.saved_body", {} of String => String)
      end
    end
  end
end
