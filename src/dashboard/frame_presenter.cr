require "./models"

module Dashboard
  # 直近の通知 1 件。
  record RecentEntry, at : Time, title : String, origin : Origin do
    # どこで出た通知か。
    enum Origin
      # PC 版から中継したもの。
      Pc
      # Frame 版が自分で出したもの。
      Frame
    end
  end

  # 直近の通知の一覧。新しいものを先頭に、決めた件数まで持つ。メモリにだけ持ち、保存はしない。
  class Recent
    CAPACITY = 6

    getter entries = [] of RecentEntry
    # 変わるたびに進む番号。
    getter revision = 0_i64

    def add(title : String, origin : RecentEntry::Origin, at : Time = Time.local) : Nil
      @entries.unshift(RecentEntry.new(at, title, origin))
      @entries.pop if @entries.size > CAPACITY
      @revision += 1
    end
  end

  # バッテリーの表示。
  record BatteryStatus, percent : Int32, charging : Bool

  # Frame 版の、ある時点の状態。
  record FrameState,
    version : String,
    # Frame の XSOverlay へ接続できているか。
    xsoverlay_connected : Bool,
    # 中継を動かしているか。
    relay_enabled : Bool,
    relay_port : Int32,
    # 中継につないでいる PC 版の数。
    pc_clients : Int32,
    # バッテリー。読めなければ nil。
    battery : BatteryStatus?,
    # PC 版がつないでいる間、Frame 版が自分では出さない通知元があるか。
    suppressing : Bool,
    recent : Array(RecentEntry)

  # Frame 版の状態を、画面へ出す内容へ直す。
  #
  # 札は XSOverlay、PC 版からの中継、バッテリーの順に並べる。
  # 文字は translate を通して引き、言語の扱いは呼び出し側に任せる。
  class FramePresenter
    def initialize(@translate : Proc(String, Hash(String, String), String))
    end

    def snapshot(state : FrameState) : Snapshot
      Snapshot.new(
        version: state.version,
        cards: [xsoverlay(state), pc(state), battery(state)],
        note: state.suppressing ? t("dashboard.recent.suppressing") : "",
        rows: state.recent.map { |entry| row(entry) },
      )
    end

    private def t(key : String, vars = {} of String => String) : String
      @translate.call(key, vars)
    end

    private def xsoverlay(state : FrameState) : Card
      title = t("dashboard.xsoverlay.title")
      return Card.new(title, t("dashboard.xsoverlay.connected"), Tone::Ok) if state.xsoverlay_connected
      Card.new(title, t("dashboard.xsoverlay.disconnected"), Tone::Ng)
    end

    private def pc(state : FrameState) : Card
      title = t("dashboard.pc.title")
      return Card.new(title, t("dashboard.pc.disabled"), Tone::Muted) unless state.relay_enabled
      if state.pc_clients == 0
        return Card.new(title, t("dashboard.pc.waiting", {"port" => state.relay_port.to_s}), Tone::Muted)
      end

      Card.new(title, t("dashboard.pc.connected", {"count" => state.pc_clients.to_s}), Tone::Ok)
    end

    private def battery(state : FrameState) : Card
      title = t("dashboard.battery.title")
      status = state.battery
      return Card.new(title, t("dashboard.battery.unknown"), Tone::Muted) unless status

      key = status.charging ? "dashboard.battery.charging" : "dashboard.battery.discharging"
      tone = if status.charging || status.percent > 20
               Tone::Ok
             elsif status.percent > 10
               Tone::Warn
             else
               Tone::Ng
             end
      Card.new(title, t(key, {"percent" => status.percent.to_s}), tone)
    end

    private def row(entry : RecentEntry) : Row
      if entry.origin.pc?
        Row.new(entry.at, t("dashboard.recent.origin_pc"), Tone::Accent, entry.title)
      else
        Row.new(entry.at, t("dashboard.recent.origin_frame"), Tone::Warn, entry.title)
      end
    end
  end
end
