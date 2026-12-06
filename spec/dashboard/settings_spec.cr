require "../spec_helper"
require "../../src/dashboard/frame_presenter"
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

private def settings_snapshot(settings = sample_settings)
  Dashboard::Snapshot.new(version: "1.2.3", cards: [] of Dashboard::Card, note: "", rows: [] of Dashboard::Row, settings: settings)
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
      "set:a.toggle:0",
      "set:a.number:-1", "set:a.number:1",
      "set:a.choice:-1", "set:a.choice:1",
    ]
    canvas.texts.should contain "切り替え"
    canvas.texts.should contain "20%"
    canvas.texts.should contain "安定版"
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

  it "いまの値を、画面に並べる項目にする" do
    config = Frame::Config.new
    config.battery.low_percent = 25
    config.update.channel = "test"
    config.service_status.enabled = false
    settings = Frame::DashboardSettings.list(config, settings_translate)

    settings.map(&.key).should eq [
      "relay.enabled", "relay.advertise", "battery.enabled", "battery.low_percent",
      "battery.critical_percent", "service_status.enabled", "update.auto_update", "update.channel",
    ]
    low = settings.find! { |setting| setting.key == "battery.low_percent" }
    low.value.should eq "25%"
    low.kind.stepper?.should be_true
    settings.find! { |setting| setting.key == "update.channel" }.value.should eq "テスト版"
    status = settings.find! { |setting| setting.key == "service_status.enabled" }
    status.on.should be_false
    status.value.should eq "オフ"
  end

  it "項目は 1 画面に収まる数にする" do
    settings = Frame::DashboardSettings.list(Frame::Config.new, settings_translate)
    hits = settings_view.render(Dashboard::SettingsSpecCanvas.new, settings_snapshot(settings), Dashboard::Page::Settings)
    settings.each { |setting| hits.any?(&.action.starts_with?("set:#{setting.key}:")).should be_true }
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
    keys = Frame::DashboardSettings.list(config, settings_translate).map(&.key)
    200.times do |index|
      config = Frame::DashboardSettings.apply(config, keys[index % keys.size], {-1, 0, 1}[(index // keys.size) % 3])
      config.validate.should be_empty
    end
  end
end

describe Dashboard::PcSettings do
  before_each { Runtime::I18n.locale = "ja" }

  it "いまの値を、画面に並べる項目にする" do
    state = Dashboard::PcSettingsState.new(
      relaying: true, sleeping: false, destination: "frame", windows: true, service_status: false, system_health: false)
    settings = Dashboard::PcSettings.list(state, settings_translate)

    settings.map(&.key).should eq [
      "relay.relaying", "sleep.manual", "sinks.xsoverlay.destination",
      "sources.windows.enabled", "sources.service_status.enabled", "sources.system_health.enabled",
    ]
    settings[0].on.should be_true
    settings[1].on.should be_false
    settings[2].value.should eq "Steam Frame"
    settings[2].kind.choice?.should be_true
  end

  it "送り先の候補を前後へ移す" do
    Dashboard::PcSettings.next_destination("auto", 1).should eq "pc"
    Dashboard::PcSettings.next_destination("auto", -1).should eq "frame"
    Dashboard::PcSettings.next_destination("frame", 1).should eq "auto"
    Dashboard::PcSettings.next_destination("unknown", 1).should eq "auto"
  end
end

describe "ダッシュボードの設定の文言" do
  it "どの言語にも、項目と値の文言がある" do
    Runtime::I18n::LOCALES.each_key do |code|
      Runtime::I18n.locale = code
      state = Dashboard::PcSettingsState.new(
        relaying: true, sleeping: false, destination: "auto", windows: true, service_status: true, system_health: true)
      texts = Dashboard::PcSettings.list(state, settings_translate).flat_map { |setting| [setting.label, setting.value] }
      texts.concat(Frame::DashboardSettings.list(Frame::Config.new, settings_translate).flat_map { |setting| [setting.label, setting.value] })
      %w[open close title on off channel.stable channel.test destination.auto destination.pc destination.frame].each do |key|
        texts << Runtime::I18n.t("dashboard.settings.#{key}")
      end
      texts.each { |text| text.should_not start_with("dashboard.") }
    end
    Runtime::I18n.locale = "ja"
  end
end
