require "./models"

module Dashboard
  # PC 版の設定のうち、ダッシュボードから変えられるものの、いまの値。
  record PcSettingsState,
    # 中継しているか（一時停止していないか）。
    relaying : Bool,
    # 睡眠中のため中継を止めているか。
    sleeping : Bool,
    # 送り先の選び方。"auto"、"pc"、"frame" のいずれか。
    destination : String,
    windows : Bool,
    service_status : Bool,
    system_health : Bool

  # ダッシュボードの設定画面に並べる項目。PC 版が使う。
  #
  # PC 版には設定ウィンドウがあり、すべての項目はそちらで変えられる。
  # ここに並べるのは、ヘッドセットをかぶったまま切り替えたくなるものだけである。
  # 上の 2 つはトレイのメニューと同じ操作で、設定ファイルには残らない。残りは設定ファイルへ書く。
  module PcSettings
    RELAYING       = "relay.relaying"
    SLEEPING       = "sleep.manual"
    DESTINATION    = "sinks.xsoverlay.destination"
    WINDOWS        = "sources.windows.enabled"
    SERVICE_STATUS = "sources.service_status.enabled"
    SYSTEM_HEALTH  = "sources.system_health.enabled"

    DESTINATIONS = %w[auto pc frame]

    def self.list(state : PcSettingsState, translate : Proc(String, Hash(String, String), String)) : Array(Setting)
      t = ->(key : String) { translate.call("dashboard.settings.#{key}", {} of String => String) }
      toggle = ->(key : String, label : String, on : Bool) do
        Setting.new(key, t.call(label), SettingKind::Toggle, t.call(on ? "on" : "off"), on)
      end
      [
        toggle.call(RELAYING, "pc.relaying", state.relaying),
        toggle.call(SLEEPING, "pc.sleeping", state.sleeping),
        Setting.new(DESTINATION, t.call("pc.destination"), SettingKind::Choice, t.call("destination.#{state.destination}")),
        toggle.call(WINDOWS, "pc.windows", state.windows),
        toggle.call(SERVICE_STATUS, "pc.service_status", state.service_status),
        toggle.call(SYSTEM_HEALTH, "pc.system_health", state.system_health),
      ]
    end

    # 送り先の候補を 1 つ動かす。知らない値からは先頭へ移る。
    def self.next_destination(current : String, direction : Int32) : String
      index = DESTINATIONS.index(current)
      return DESTINATIONS.first unless index

      DESTINATIONS[(index + (direction < 0 ? -1 : 1)) % DESTINATIONS.size]
    end
  end
end
