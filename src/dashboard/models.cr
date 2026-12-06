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

  # 画面へ出す、ある時点の状態。同じ値なら同じ画面になる。
  record Snapshot,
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
end
