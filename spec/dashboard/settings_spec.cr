require "../spec_helper"
require "../../src/dashboard/frame_presenter"
require "../../src/config/models"
require "../../src/dashboard/pc_settings"
require "../../src/dashboard/shared_openvr_overlay"
require "../../src/dashboard/usecase"
require "../../src/frame/dashboard_settings"
require "../../src/runtime/i18n"

# 描いた文字を記録するだけの Canvas。抽象メソッドの既定値の書き方を合わせるため、同じモジュールの中に置く。
module Dashboard
  class SettingsSpecCanvas < Canvas
    getter texts = [] of String
    getter width : Int32 = View::WIDTH
    getter height : Int32 = View::HEIGHT

    def clear(color : Color) : Nil
    end

    def fill_rect(x : Float64, y : Float64, w : Float64, h : Float64, color : Color, radius : Float64 = 0.0) : Nil
    end

    def stroke_rect(x : Float64, y : Float64, w : Float64, h : Float64, color : Color, radius : Float64 = 0.0, line : Float64 = 2.0) : Nil
    end

    def line(x1 : Float64, y1 : Float64, x2 : Float64, y2 : Float64, color : Color, width : Float64 = 2.0) : Nil
    end

    def arc(cx : Float64, cy : Float64, radius : Float64, from : Float64, to : Float64, color : Color, width : Float64 = 2.0) : Nil
    end

    def text(x : Float64, y : Float64, text : String, size : Float64, color : Color, bold : Bool = false, align : Align = Align::Left) : Nil
      @texts << text
    end

    def text_width(text : String, size : Float64, bold : Bool = false) : Float64
      text.size * size / 2
    end

    def rgba : Bytes
      Bytes.new(@width * @height * 4)
    end
  end
end

# 押された位置を外から積める、SteamVR の代わり。
private class PointerOverlay < Dashboard::OverlayRepository
  getter? opened : Bool = false
  getter frames = 0
  getter pointer = [] of {Int32, Int32}
  getter pending = [] of Dashboard::Click
  property? accept_raw : Bool = true

  def open : Bool
    @opened = true
  end

  def close : Nil
    @opened = false
  end

  def create_dashboard(key : String, name : String, width_m : Float32) : UInt64?
    7_u64
  end

  def destroy(handle : UInt64) : Nil
  end

  def set_raw(handle : UInt64, pixels : Bytes, width : Int32, height : Int32) : Bool
    @frames += 1 if accept_raw?
    accept_raw?
  end

  def set_thumbnail(pixels : Bytes, width : Int32, height : Int32) : Bool
    true
  end

  def enable_pointer(handle : UInt64, width : Int32, height : Int32) : Bool
    @pointer << {width, height}
    true
  end

  def clicks(handle : UInt64, height : Int32) : Array(Dashboard::Click)
    found = @pending.dup
    @pending.clear
    found
  end

  def visible?(handle : UInt64) : Bool
    true
  end

  def quit_requested? : Bool
    false
  end
end

private def settings_translate
  ->(key : String, vars : Hash(String, String)) { Runtime::I18n.t(key, vars) }
end

private def settings_view
  Dashboard::View.new(settings_translate)
end

private def sample_settings
  [
    Dashboard::Setting.new("a.toggle", "切り替え", Dashboard::SettingKind::Toggle, "オン", true),
    Dashboard::Setting.new("a.number", "数値", Dashboard::SettingKind::Stepper, "20%"),
    Dashboard::Setting.new("a.choice", "候補", Dashboard::SettingKind::Choice, "安定版"),
  ]
end

# 項目を 1 つのタブへ入れる。項目が無ければタブも無しにする。
private def one_tab(settings : Array(Dashboard::Setting)) : Array(Dashboard::SettingsTab)
  return [] of Dashboard::SettingsTab if settings.empty?
  [Dashboard::SettingsTab.new("first", "最初", settings)]
end

private def settings_snapshot(settings = sample_settings, tabs : Array(Dashboard::SettingsTab)? = nil)
  Dashboard::Snapshot.new(
    version: "1.2.3", cards: [] of Dashboard::Card, note: "", rows: [] of Dashboard::Row,
    settings: tabs || one_tab(settings))
end

private def two_tabs
  [
    Dashboard::SettingsTab.new("first", "最初", sample_settings),
    Dashboard::SettingsTab.new("second", "次", [
      Dashboard::Setting.new("", "まとまり", Dashboard::SettingKind::Heading, ""),
      Dashboard::Setting.new("b.toggle", "別の切り替え", Dashboard::SettingKind::Toggle, "オフ", false),
    ]),
  ]
end

# 押せる場所の中央。
private def center(hit : Dashboard::Hit) : Dashboard::Click
  Dashboard::Click.new(hit.x + hit.w / 2, hit.y + hit.h / 2)
end

private def hit_for(hits : Array(Dashboard::Hit), action : String) : Dashboard::Hit
  hits.find { |hit| hit.action == action } || raise "押せる場所が無い: #{action}"
end

describe Dashboard::View do
  before_each { Runtime::I18n.locale = "ja" }

  it "設定の項目があれば、状態のページに設定のボタンを出す" do
    canvas = Dashboard::SettingsSpecCanvas.new
    hits = settings_view.render(canvas, settings_snapshot)

    hits.map(&.action).should eq [Dashboard::View::ACTION_OPEN_SETTINGS]
    canvas.texts.should contain "設定"
  end

  it "設定の項目が無ければ、押せる場所を作らない" do
    canvas = Dashboard::SettingsSpecCanvas.new
    hits = settings_view.render(canvas, settings_snapshot([] of Dashboard::Setting), Dashboard::Page::Settings)

    hits.should be_empty
    canvas.texts.should contain "KxNotifyUtils"
  end

  it "設定のページに、項目ごとの押せる場所と戻るボタンを出す" do
    canvas = Dashboard::SettingsSpecCanvas.new
    hits = settings_view.render(canvas, settings_snapshot, Dashboard::Page::Settings)

    hits.map(&.action).should eq [
      Dashboard::View::ACTION_CLOSE_SETTINGS,
      "tab:first",
      "set:a.toggle:0",
      "set:a.number:-1", "set:a.number:1",
      "set:a.choice:-1", "set:a.choice:1",
    ]
    canvas.texts.should contain "切り替え"
    canvas.texts.should contain "20%"
    canvas.texts.should contain "安定版"
  end

  it "タブを並べ、選んだタブの項目だけを出す。見出しは押せない" do
    canvas = Dashboard::SettingsSpecCanvas.new
    hits = settings_view.render(canvas, settings_snapshot(tabs: two_tabs), Dashboard::Page::Settings, "second")

    hits.map(&.action).should eq [Dashboard::View::ACTION_CLOSE_SETTINGS, "tab:first", "tab:second", "set:b.toggle:0"]
    canvas.texts.should contain "最初"
    canvas.texts.should contain "まとまり"
    canvas.texts.should contain "別の切り替え"
    canvas.texts.should_not contain "切り替え"
  end

  it "知らない名前のタブを頼まれたら、先頭のタブを出す" do
    hits = settings_view.render(Dashboard::SettingsSpecCanvas.new, settings_snapshot(tabs: two_tabs), Dashboard::Page::Settings, "missing")
    hits.map(&.action).should contain "set:a.toggle:0"
  end

  it "押せる場所は画面の中に収まり、互いに重ならない" do
    settings = Array.new(12) { |index| Dashboard::Setting.new("k#{index}", "項目", Dashboard::SettingKind::Stepper, "1") }
    hits = settings_view.render(Dashboard::SettingsSpecCanvas.new, settings_snapshot(settings), Dashboard::Page::Settings)

    hits.each do |hit|
      (hit.x >= 0 && hit.x + hit.w <= Dashboard::View::WIDTH).should be_true
      (hit.y >= 0 && hit.y + hit.h <= Dashboard::View::HEIGHT).should be_true
    end
    hits.each_combination(2) do |(first, second)|
      apart = first.x + first.w <= second.x || second.x + second.w <= first.x ||
              first.y + first.h <= second.y || second.y + second.h <= first.y
      apart.should be_true
    end
  end
end

describe Dashboard::Usecase do
  before_each { Runtime::I18n.locale = "ja" }

  it "タブを作ったら、レーザーで押せるようにする" do
    overlay = PointerOverlay.new
    usecase = Dashboard::Usecase.new(overlay, settings_view, "KxNotifyUtils",
      -> { Dashboard::SettingsSpecCanvas.new.as(Dashboard::Canvas?) }, -> { settings_snapshot })
    usecase.tick

    overlay.pointer.should eq [{Dashboard::View::WIDTH, Dashboard::View::HEIGHT}]
  end

  it "設定のボタンを押すと設定のページへ移り、戻るボタンで戻る" do
    overlay = PointerOverlay.new
    usecase = Dashboard::Usecase.new(overlay, settings_view, "KxNotifyUtils",
      -> { Dashboard::SettingsSpecCanvas.new.as(Dashboard::Canvas?) }, -> { settings_snapshot })
    now = Time.instant
    usecase.tick(now)
    overlay.frames.should eq 1

    status = settings_view.render(Dashboard::SettingsSpecCanvas.new, settings_snapshot)
    overlay.pending << center(hit_for(status, Dashboard::View::ACTION_OPEN_SETTINGS))
    usecase.tick(now + 100.milliseconds)
    usecase.page.settings?.should be_true
    overlay.frames.should eq 2

    settings = settings_view.render(Dashboard::SettingsSpecCanvas.new, settings_snapshot, Dashboard::Page::Settings)
    overlay.pending << center(hit_for(settings, Dashboard::View::ACTION_CLOSE_SETTINGS))
    usecase.tick(now + 200.milliseconds)
    usecase.page.status?.should be_true
    overlay.frames.should eq 3
  end

  it "項目を押すと変更を頼み、次の拍で変わった値を描く" do
    overlay = PointerOverlay.new
    changes = [] of {String, Int32}
    settings = sample_settings
    usecase = Dashboard::Usecase.new(overlay, settings_view, "KxNotifyUtils",
      -> { Dashboard::SettingsSpecCanvas.new.as(Dashboard::Canvas?) }, -> { settings_snapshot(settings) },
      change: ->(key : String, direction : Int32) { changes << {key, direction}; nil })
    now = Time.instant
    usecase.tick(now)
    usecase.act(Dashboard::View::ACTION_OPEN_SETTINGS)
    usecase.tick(now + 2.seconds)
    frames = overlay.frames

    page = settings_view.render(Dashboard::SettingsSpecCanvas.new, settings_snapshot, Dashboard::Page::Settings)
    overlay.pending << center(hit_for(page, "set:a.number:1"))
    overlay.pending << center(hit_for(page, "set:a.toggle:0"))
    usecase.tick(now + 2100.milliseconds)
    changes.should eq [{"a.number", 1}, {"a.toggle", 0}]

    # 変更の反映は拍を抜けたあとに行われる。1 秒の間隔を待たずに、次の拍で描き直す。
    settings = [Dashboard::Setting.new("a.number", "数値", Dashboard::SettingKind::Stepper, "25%")]
    usecase.tick(now + 2200.milliseconds)
    overlay.frames.should eq frames + 1
  end

  it "タブを押すと、そのタブへ移って描き直す" do
    overlay = PointerOverlay.new
    usecase = Dashboard::Usecase.new(overlay, settings_view, "KxNotifyUtils",
      -> { Dashboard::SettingsSpecCanvas.new.as(Dashboard::Canvas?) }, -> { settings_snapshot(tabs: two_tabs) })
    now = Time.instant
    usecase.tick(now)
    usecase.act(Dashboard::View::ACTION_OPEN_SETTINGS)
    usecase.tick(now + 2.seconds)
    frames = overlay.frames

    page = settings_view.render(Dashboard::SettingsSpecCanvas.new, settings_snapshot(tabs: two_tabs), Dashboard::Page::Settings)
    overlay.pending << center(hit_for(page, "tab:second"))
    usecase.tick(now + 2100.milliseconds)
    usecase.tab.should eq "second"
    overlay.frames.should eq frames + 1
  end

  it "押せる場所の外を押しても何もしない" do
    overlay = PointerOverlay.new
    changes = [] of {String, Int32}
    usecase = Dashboard::Usecase.new(overlay, settings_view, "KxNotifyUtils",
      -> { Dashboard::SettingsSpecCanvas.new.as(Dashboard::Canvas?) }, -> { settings_snapshot },
      change: ->(key : String, direction : Int32) { changes << {key, direction}; nil })
    now = Time.instant
    usecase.tick(now)

    overlay.pending << Dashboard::Click.new(10.0, 600.0)
    usecase.tick(now + 100.milliseconds)
    usecase.page.status?.should be_true
    changes.should be_empty
    overlay.frames.should eq 1
  end

  it "画面を渡せなかった間は、出たままの画面の押せる場所で判定する" do
    overlay = PointerOverlay.new
    changes = [] of {String, Int32}
    usecase = Dashboard::Usecase.new(overlay, settings_view, "KxNotifyUtils",
      -> { Dashboard::SettingsSpecCanvas.new.as(Dashboard::Canvas?) }, -> { settings_snapshot },
      change: ->(key : String, direction : Int32) { changes << {key, direction}; nil })
    now = Time.instant
    usecase.tick(now)

    # 設定のページへ移ろうとしたが、画面を渡せなかった。SteamVR には状態のページが出たままである。
    overlay.accept_raw = false
    status = settings_view.render(Dashboard::SettingsSpecCanvas.new, settings_snapshot)
    overlay.pending << center(hit_for(status, Dashboard::View::ACTION_OPEN_SETTINGS))
    usecase.tick(now + 100.milliseconds)

    page = settings_view.render(Dashboard::SettingsSpecCanvas.new, settings_snapshot, Dashboard::Page::Settings)
    overlay.pending << center(hit_for(page, "set:a.toggle:0"))
    usecase.tick(now + 200.milliseconds)
    changes.should be_empty

    # 渡せるようになったら、設定のページの場所で判定する。
    overlay.accept_raw = true
    usecase.tick(now + 2.seconds)
    overlay.pending << center(hit_for(page, "set:a.toggle:0"))
    usecase.tick(now + 2100.milliseconds)
    changes.should eq [{"a.toggle", 0}]
  end

  it "形の合わない名前は無視する" do
    changes = [] of {String, Int32}
    usecase = Dashboard::Usecase.new(PointerOverlay.new, settings_view, "KxNotifyUtils",
      -> { Dashboard::SettingsSpecCanvas.new.as(Dashboard::Canvas?) }, -> { settings_snapshot },
      change: ->(key : String, direction : Int32) { changes << {key, direction}; nil })

    usecase.act("set:a.number")
    usecase.act("set::1")
    usecase.act("set:a.number:x")
    usecase.act("unknown")
    changes.should be_empty

    usecase.act("set:a.number:9")
    changes.should eq [{"a.number", 1}]
  end
end

# SteamVR の代わりに呼ばれる関数。C の関数ポインタとして渡すので、値は外の変数に置く。
module FakePointerCalls
  class_property input_method = -1
  class_property scale = {0.0_f32, 0.0_f32}
  class_property events = [] of {UInt32, Float32, Float32}

  def self.table : Dashboard::LibOpenVROverlay::IVROverlayFnTable*
    table = Pointer(Dashboard::LibOpenVROverlay::IVROverlayFnTable).malloc(1)
    table.value.set_overlay_input_method = ->(_handle : UInt64, method : Int32) do
      FakePointerCalls.input_method = method
      0
    end.pointer
    table.value.set_overlay_mouse_scale = ->(_handle : UInt64, scale : Dashboard::LibOpenVROverlay::HmdVector2*) do
      FakePointerCalls.scale = {scale.value.v[0], scale.value.v[1]}
      0
    end.pointer
    table.value.poll_next_overlay_event = ->(_handle : UInt64, event : Void*, size : UInt32) do
      queued = FakePointerCalls.events.shift?
      if queued
        bytes = Bytes.new(event.as(UInt8*), size)
        bytes.fill(0_u8)
        offset = Dashboard::OverlayPointer::DATA_OFFSET
        IO::ByteFormat::SystemEndian.encode(queued[0], bytes[0, 4])
        IO::ByteFormat::SystemEndian.encode(queued[1], bytes[offset, 4])
        IO::ByteFormat::SystemEndian.encode(queued[2], bytes[offset + 4, 4])
        true
      else
        false
      end
    end.pointer
    table
  end
end

describe Dashboard::OverlayPointer do
  it "マウスの入力と、画素の大きさの座標を頼む" do
    error = Dashboard::OverlayPointer.enable(FakePointerCalls.table, 7_u64, 1024, 640)

    error.should eq 0
    FakePointerCalls.input_method.should eq Dashboard::LibOpenVROverlay::OVERLAY_INPUT_METHOD_MOUSE
    FakePointerCalls.scale.should eq({1024.0_f32, 640.0_f32})
  end

  it "イベントを読み切り、押して離した位置だけを、左上を原点にして返す" do
    FakePointerCalls.events.clear
    FakePointerCalls.events << {300_u32, 1.0_f32, 2.0_f32}
    FakePointerCalls.events << {302_u32, 100.0_f32, 40.0_f32}
    FakePointerCalls.events << {301_u32, 3.0_f32, 4.0_f32}
    FakePointerCalls.events << {302_u32, 10.0_f32, 640.0_f32}

    clicks = Dashboard::OverlayPointer.clicks(FakePointerCalls.table, 7_u64, 640)
    clicks.should eq [Dashboard::Click.new(100.0, 600.0), Dashboard::Click.new(10.0, 0.0)]
    FakePointerCalls.events.should be_empty
  end

  it "大きさの足りないイベントは読まない" do
    Dashboard::OverlayPointer.click(Bytes.new(8), 12, 640).should be_nil
  end

  it "借りた接続でも、同じ手順で押された位置を読む" do
    table = FakePointerCalls.table.as(Void*)
    overlay = Dashboard::SharedOpenVROverlay.new(-> { true }, -> { 1_i64 }, ->(_version : String) { table })
    overlay.enable_pointer(7_u64, 1024, 640).should be_false
    overlay.clicks(7_u64, 640).should be_empty

    overlay.open
    overlay.enable_pointer(7_u64, 1024, 640).should be_true
    FakePointerCalls.events << {302_u32, 5.0_f32, 5.0_f32}
    overlay.clicks(7_u64, 640).should eq [Dashboard::Click.new(5.0, 635.0)]
  end
end

describe Frame::DashboardSettings do
  before_each { Runtime::I18n.locale = "ja" }

  it "いまの値を、PC 版の設定ウィンドウと同じ名前のタブへ並べる" do
    config = Frame::Config.new
    config.battery.low_percent = 25
    config.update.channel = "test"
    config.service_status.enabled = false
    tabs = Frame::DashboardSettings.tabs(config, settings_translate)

    tabs.map(&.label).should eq ["全般", "監視対象", "PC 版からの中継"]
    tabs[0].settings.map(&.label).should eq ["更新の確認", "自動で更新する", "更新を追うチャンネル"]
    tabs[1].settings.map(&.key).should eq [
      "", "battery.enabled", "battery.low_percent", "battery.critical_percent", "", "service_status.enabled",
    ]
    settings = tabs.flat_map(&.settings)
    low = settings.find! { |setting| setting.key == "battery.low_percent" }
    low.value.should eq "25%"
    low.kind.stepper?.should be_true
    settings.find! { |setting| setting.key == "update.channel" }.value.should eq "test: プレリリースも受け取る"
    status = settings.find! { |setting| setting.key == "service_status.enabled" }
    status.on.should be_false
    status.value.should eq "オフ"
  end

  it "並べる項目は、変え方を知っている項目と一致する" do
    keys = Frame::DashboardSettings.tabs(Frame::Config.new, settings_translate).flat_map(&.settings).map(&.key).reject(&.empty?)
    keys.sort.should eq Frame::DashboardSettings::KEYS.sort
  end

  it "どのタブの項目も 1 画面に収まる" do
    tabs = Frame::DashboardSettings.tabs(Frame::Config.new, settings_translate)
    tabs.each do |tab|
      hits = settings_view.render(Dashboard::SettingsSpecCanvas.new, settings_snapshot(tabs: tabs), Dashboard::Page::Settings, tab.key)
      tab.settings.reject(&.kind.heading?).each do |setting|
        hits.any?(&.action.starts_with?("set:#{setting.key}:")).should be_true
      end
    end
  end

  it "入と切を切り替える。元の設定は書き換えない" do
    config = Frame::Config.new
    updated = Frame::DashboardSettings.apply(config, "battery.enabled", 0)

    updated.battery.enabled.should be_false
    config.battery.enabled.should be_true
  end

  it "残量のしきい値を 5 ずつ動かす" do
    config = Frame::Config.new
    Frame::DashboardSettings.apply(config, "battery.low_percent", 1).battery.low_percent.should eq 25
    Frame::DashboardSettings.apply(config, "battery.low_percent", -1).battery.low_percent.should eq 15
    config.battery.low_percent = 22
    Frame::DashboardSettings.apply(config, "battery.low_percent", 1).battery.low_percent.should eq 25
    Frame::DashboardSettings.apply(config, "battery.low_percent", -1).battery.low_percent.should eq 20
  end

  it "1 回目の残量は 2 回目より上に、2 回目は 1 回目より下に保つ" do
    config = Frame::Config.new
    config.battery.low_percent = 15
    config.battery.critical_percent = 10
    Frame::DashboardSettings.apply(config, "battery.low_percent", -1).battery.low_percent.should eq 11
    Frame::DashboardSettings.apply(config, "battery.critical_percent", 1).battery.critical_percent.should eq 14

    config.battery.low_percent = 99
    Frame::DashboardSettings.apply(config, "battery.low_percent", 1).battery.low_percent.should eq 99
    config.battery.critical_percent = 1
    Frame::DashboardSettings.apply(config, "battery.critical_percent", -1).battery.critical_percent.should eq 1
  end

  it "更新のチャンネルを前後へ移す" do
    config = Frame::Config.new
    Frame::DashboardSettings.apply(config, "update.channel", 1).update.channel.should eq "test"
    Frame::DashboardSettings.apply(config, "update.channel", -1).update.channel.should eq "test"
    config.update.channel = "test"
    Frame::DashboardSettings.apply(config, "update.channel", 1).update.channel.should eq "stable"
  end

  it "知らない項目では何も変えない" do
    config = Frame::Config.new
    Frame::DashboardSettings.apply(config, "relay.token", 1).should be config
    Frame::DashboardSettings.apply(config, "dashboard.enabled", 0).should be config
  end

  it "項目 1 つの値だけを、別の設定へ写す" do
    changed = Frame::Config.new
    changed.battery.low_percent = 30
    changed.relay.enabled = false
    disk = Frame::Config.new
    disk.relay.port = 50000

    merged = Frame::DashboardSettings.copy(changed, disk, "battery.low_percent")
    merged.battery.low_percent.should eq 30
    merged.relay.port.should eq 50000
    merged.relay.enabled.should be_true
    disk.battery.low_percent.should eq 20
    Frame::DashboardSettings.copy(changed, disk, "relay.token").should be disk
  end

  it "どの操作のあとも、検証を通る設定を返す" do
    config = Frame::Config.new
    keys = Frame::DashboardSettings::KEYS
    200.times do |index|
      config = Frame::DashboardSettings.apply(config, keys[index % keys.size], {-1, 0, 1}[(index // keys.size) % 3])
      config.validate.should be_empty
    end
  end
end

# 設定画面が値を読む JSON。初期設定に、通知先と通知元の書かれていないキーを足す。
private def pc_tree : JSON::Any
  tree = JSON.parse(Config::Root.default.to_json)
  sink = tree["sinks"].as_h["xsoverlay"].as_h
  sink["destination"] = JSON::Any.new("auto")
  sink["transport"] = JSON::Any.new("websocket")
  tree["sources"].as_h["system_health"] = JSON.parse(%({"enabled": false, "polling_interval_s": 5}))
  tree
end

private def pc_runtime(relaying = true, sleeping = false)
  Dashboard::PcRuntime.new(relaying: relaying, sleeping: sleeping)
end

private def pc_change(key : String, direction : Int32, tree = pc_tree)
  Dashboard::PcSettings.change(tree, key, direction)
end

describe Dashboard::PcSettings do
  before_each { Runtime::I18n.locale = "ja" }

  it "設定ウィンドウと同じ名前のタブを、同じ順に並べる" do
    tabs = Dashboard::PcSettings.tabs(pc_tree, pc_runtime, settings_translate)
    tabs.map(&.label).should eq ["全般", "睡眠時の停止", "監視対象", "システムヘルス", "通知先", "既定の通知設定"]
  end

  it "タブの中は、設定ウィンドウと同じ枠と項目の名前で並べる" do
    tabs = Dashboard::PcSettings.tabs(pc_tree, pc_runtime, settings_translate)
    tabs[1].settings.map(&.label).should eq [
      "スケジュール", "決まった時間帯は中継しない", "開始時刻", "終了時刻",
      "おやすみモード", "おやすみモード", "おやすみモードの長さ (時間)",
      "OyasumiVR", "OyasumiVR の睡眠モード中は中継しない", "睡眠モードの確認間隔 (秒)",
    ]
    tabs[2].settings.map(&.kind.heading?).should eq [true, false, false, true, false, true, false, false]
  end

  it "いまの値を出す" do
    tabs = Dashboard::PcSettings.tabs(pc_tree, pc_runtime(relaying: false, sleeping: true), settings_translate)
    settings = tabs.flat_map(&.settings)
    find = ->(key : String) { settings.find! { |setting| setting.key == key } }

    find.call("runtime.relaying").on.should be_false
    find.call("runtime.sleeping").on.should be_true
    find.call("log_level").value.should eq "info"
    find.call("update.channel").value.should eq "stable: 安定版だけ受け取る"
    find.call("sleep.schedule.start").value.should eq "01:00"
    find.call("sources.windows.polling_interval_ms").value.should eq "500"
    find.call("sinks.xsoverlay.destination").value.should eq "自動"
    find.call("defaults.dynamic_timeout").value.should eq "標準 (3 から 15 秒)"
    find.call("defaults.opacity").value.should eq "0.75"
  end

  it "どのタブの項目も 1 画面に収まる" do
    tabs = Dashboard::PcSettings.tabs(pc_tree, pc_runtime, settings_translate)
    tabs.each do |tab|
      tab.settings.size.should eq Dashboard::PcSettings::TABS.find!(&.key.==(tab.key)).items.size
      hits = settings_view.render(Dashboard::SettingsSpecCanvas.new, settings_snapshot(tabs: tabs), Dashboard::Page::Settings, tab.key)
      tab.settings.reject(&.kind.heading?).each do |setting|
        hits.any?(&.action.starts_with?("set:#{setting.key}:")).should be_true
      end
    end
  end

  it "値の無い項目は出さない" do
    tree = pc_tree
    tree["sources"].as_h.delete("system_health")
    settings = Dashboard::PcSettings.tabs(tree, pc_runtime, settings_translate).flat_map(&.settings)
    settings.map(&.key).should_not contain "sources.system_health.enabled"
  end

  it "入と切、候補、数値を動かし、書き換える場所と新しい値を返す" do
    pc_change("update.check_enabled", 0).should eq({["update", "check_enabled"], JSON::Any.new(false)})
    pc_change("sinks.xsoverlay.destination", 1).should eq({["sinks", "xsoverlay", "destination"], JSON::Any.new("pc")})
    pc_change("sinks.xsoverlay.destination", -1).not_nil![1].should eq JSON::Any.new("frame")
    pc_change("sources.windows.polling_interval_ms", 1).not_nil![1].should eq JSON::Any.new(600_i64)
    pc_change("sources.windows.polling_interval_ms", -1).not_nil![1].should eq JSON::Any.new(400_i64)
    pc_change("defaults.opacity", 1).not_nil![1].should eq JSON::Any.new(0.8)
    pc_change("defaults.opacity", -1).not_nil![1].should eq JSON::Any.new(0.7)
    pc_change("defaults.timeout", -1).not_nil![1].should eq JSON::Any.new(0.5)
  end

  it "範囲の端では動かさない" do
    tree = pc_tree
    tree["sleep"].as_h["manual_duration_h"] = JSON::Any.new(24_i64)
    pc_change("sleep.manual_duration_h", 1, tree).should be_nil
    tree["defaults"].as_h["timeout"] = JSON::Any.new(0.5)
    pc_change("defaults.timeout", -1, tree).should be_nil
  end

  it "時刻を 30 分ずつ動かし、日付をまたいで回る" do
    pc_change("sleep.schedule.start", 1).not_nil![1].should eq JSON::Any.new("01:30")
    pc_change("sleep.schedule.start", -1).not_nil![1].should eq JSON::Any.new("00:30")
    tree = pc_tree
    tree["sleep"].as_h["schedule"].as_h["start"] = JSON::Any.new("23:45")
    pc_change("sleep.schedule.start", 1, tree).not_nil![1].should eq JSON::Any.new("00:00")
    pc_change("sleep.schedule.start", -1, tree).not_nil![1].should eq JSON::Any.new("23:30")
  end

  it "簡単設定は、候補の係数の組へ差し替える" do
    path, value = pc_change("defaults.dynamic_timeout", 1).not_nil!
    path.should eq ["defaults", "dynamic_timeout"]
    Config::DynamicTimeout.from_json(value.to_json).preset_name.should eq "long"

    tree = pc_tree
    tree["defaults"].as_h["dynamic_timeout"] = JSON.parse(%({"base": 1.5, "reading_speed": 10.0, "min": 2.0, "max": 9.0}))
    settings = Dashboard::PcSettings.tabs(tree, pc_runtime, settings_translate).flat_map(&.settings)
    settings.find! { |setting| setting.key == "defaults.dynamic_timeout" }.value.should eq "カスタム (係数を自分で決める)"
    Config::DynamicTimeout.from_json(pc_change("defaults.dynamic_timeout", 1, tree).not_nil![1].to_json).preset_name.should eq "shortest"
  end

  it "設定ファイルに残らない項目と、知らない項目では何も返さない" do
    pc_change("runtime.relaying", 0).should be_nil
    pc_change("sinks.xsoverlay.frame_token", 1).should be_nil
    pc_change("", 0).should be_nil
  end

  it "返した値は、設定へ載せると検証できる形になる" do
    root = Config::Root.default
    Dashboard::PcSettings::TABS.flat_map(&.items).reject { |item| item.type.heading? || item.type.runtime? }.each do |item|
      [-1, 1].each do |direction|
        change = pc_change(item.key, direction)
        next unless change
        root.with_value(change[0], change[1]).to_json.should_not be_empty
      end
    end
  end
end

describe "ダッシュボードの設定の文言" do
  it "どの言語にも、タブ、項目、値の文言がある" do
    Runtime::I18n::LOCALES.each_key do |code|
      Runtime::I18n.locale = code
      tabs = Dashboard::PcSettings.tabs(pc_tree, pc_runtime, settings_translate) +
             Frame::DashboardSettings.tabs(Frame::Config.new, settings_translate)
      texts = tabs.map(&.label) + tabs.flat_map(&.settings).flat_map { |setting| [setting.label, setting.value] }
      %w[open close title on off destination.auto destination.pc destination.frame].each do |key|
        texts << Runtime::I18n.t("dashboard.settings.#{key}")
      end
      texts.each do |text|
        text.should_not start_with("dashboard.")
        text.should_not start_with("settings.")
      end
    end
    Runtime::I18n.locale = "ja"
  end
end
