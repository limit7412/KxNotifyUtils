require "../spec_helper"
require "../../src/dashboard/frame_presenter"
require "../../src/dashboard/shared_openvr_overlay"
require "../../src/dashboard/usecase"
require "../../src/frame/dashboard_settings"
require "../../src/frame_relay/models"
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

# 測った字数を数える Canvas。
module Dashboard
  class CountingSpecCanvas < SettingsSpecCanvas
    getter measured = 0_i64

    def text_width(text : String, size : Float64, bold : Bool = false) : Float64
      @measured += text.size
      super
    end
  end

  # 太字の幅が通常より広い Canvas。英字の書体の振る舞いに合わせる。
  class BoldWideSpecCanvas < SettingsSpecCanvas
    def text_width(text : String, size : Float64, bold : Bool = false) : Float64
      super * (bold ? 1.25 : 1.0)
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

  # 次に読まれたときに返す、キーボードの結果。
  property typed : String? = nil
  property? keyboard_closed : Bool = false
  # 出したキーボード。説明、最初の文字、改行を打てるかの順である。
  getter keyboards = [] of {String, String, Bool}
  property? accept_keyboard : Bool = true

  # 次に読まれたときに返す、スティックで送った量。
  property scrolled : Float64 = 0.0
  # 次に読まれたときに返す、レーザーの動き。積んであれば、pending の代わりにこれを返す。
  getter motions = [] of Dashboard::PointerEvent

  def input(handle : UInt64, height : Int32) : Dashboard::Input
    found = Dashboard::Input.new(@pending.dup, @typed, keyboard_closed?, scroll: @scrolled,
      motions: @motions.empty? ? nil : @motions.dup)
    @motions.clear
    @pending.clear
    @typed = nil
    @keyboard_closed = false
    @scrolled = 0.0
    found
  end

  def show_keyboard(handle : UInt64, description : String, text : String, multiline : Bool) : Bool
    @keyboards << {description, text, multiline} if accept_keyboard?
    accept_keyboard?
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
  # キーボードに打ってある文字と、出すように頼まれたキーボード（説明、最初の文字、行の種類、フラグ）。
  class_property keyboard_text = ""
  class_property shown = [] of {String, String, Int32, UInt32}
  # 立てるように頼まれたフラグ（フラグ、入切）。
  class_property flags = [] of {Int32, Bool}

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
    table.value.set_overlay_flag = ->(_handle : UInt64, flag : Int32, enabled : Bool) do
      FakePointerCalls.flags << {flag, enabled}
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
    table.value.show_keyboard_for_overlay = ->(_handle : UInt64, _mode : Int32, line : Int32, flags : UInt32, description : UInt8*, _max : UInt32, text : UInt8*, _user : UInt64) do
      FakePointerCalls.shown << {String.new(description), String.new(text), line, flags}
      0
    end.pointer
    table.value.get_keyboard_text = ->(buffer : UInt8*, size : UInt32) do
      bytes = FakePointerCalls.keyboard_text.to_slice
      length = Math.min(bytes.size, size.to_i - 1)
      buffer.copy_from(bytes.to_unsafe, length)
      buffer[length] = 0_u8
      length.to_u32
    end.pointer
    table
  end
end

describe Dashboard::OverlayPointer do
  it "キーボードを、フラグを付けずに出す。改行を打てるかは行の種類で伝える" do
    FakePointerCalls.shown.clear
    table = FakePointerCalls.table
    Dashboard::OverlayPointer.show_keyboard(table, 7_u64, "ホスト名", "frame.local", false).should eq 0
    Dashboard::OverlayPointer.show_keyboard(table, 7_u64, "対象", "a\nb", true).should eq 0

    FakePointerCalls.shown.should eq [
      {"ホスト名", "frame.local", Dashboard::LibOpenVROverlay::TEXT_INPUT_SINGLE_LINE, 0_u32},
      {"対象", "a\nb", Dashboard::LibOpenVROverlay::TEXT_INPUT_MULTIPLE_LINES, 0_u32},
    ]
  end

  it "キーボードの完了が届いたら、打ってある文字を読む" do
    FakePointerCalls.events.clear
    FakePointerCalls.keyboard_text = "frame.local と日本語"
    FakePointerCalls.events << {1202_u32, 0.0_f32, 0.0_f32}
    FakePointerCalls.events << {1200_u32, 0.0_f32, 0.0_f32}

    input = Dashboard::OverlayPointer.input(FakePointerCalls.table, 7_u64, 640)
    input.typed.should eq "frame.local と日本語"
    input.keyboard_closed.should be_true
    input.clicks.should be_empty
  end

  it "完了を押さずに閉じたときは、文字を読まない" do
    FakePointerCalls.events.clear
    FakePointerCalls.events << {1200_u32, 0.0_f32, 0.0_f32}

    input = Dashboard::OverlayPointer.input(FakePointerCalls.table, 7_u64, 640)
    input.typed.should be_nil
    input.keyboard_closed.should be_true
  end

  it "借りた接続でも、同じ手順でキーボードを出す" do
    FakePointerCalls.shown.clear
    table = FakePointerCalls.table.as(Void*)
    overlay = Dashboard::SharedOpenVROverlay.new(-> { true }, -> { 1_i64 }, ->(_version : String) { table })
    overlay.show_keyboard(7_u64, "欄", "値", false).should be_false

    overlay.open
    overlay.show_keyboard(7_u64, "欄", "値", false).should be_true
    FakePointerCalls.shown.size.should eq 1
  end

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

    input = Dashboard::OverlayPointer.input(FakePointerCalls.table, 7_u64, 640)
    input.typed.should be_nil
    input.keyboard_closed.should be_false
    input.clicks.should eq [Dashboard::Click.new(100.0, 600.0), Dashboard::Click.new(10.0, 0.0)]
    FakePointerCalls.events.should be_empty
  end

  it "アイコンの「閉じる」を出すフラグを立てる" do
    FakePointerCalls.flags.clear
    Dashboard::OverlayPointer.enable_close(FakePointerCalls.table, 7_u64).should eq 0
    FakePointerCalls.flags.should eq [{1 << 25, true}]
  end

  it "アイコンの「閉じる」が押されたことを読む" do
    FakePointerCalls.events.clear
    FakePointerCalls.events << {534_u32, 0.0_f32, 0.0_f32}

    input = Dashboard::OverlayPointer.input(FakePointerCalls.table, 7_u64, 640)
    input.closed.should be_true
    input.keyboard_closed.should be_false
    input.clicks.should be_empty
  end

  it "大きさの足りないイベントは読まない" do
    Dashboard::OverlayPointer.click(Bytes.new(8), 12, 640).should be_nil
  end

  it "借りた接続でも、同じ手順で押された位置を読む" do
    table = FakePointerCalls.table.as(Void*)
    overlay = Dashboard::SharedOpenVROverlay.new(-> { true }, -> { 1_i64 }, ->(_version : String) { table })
    overlay.enable_pointer(7_u64, 1024, 640).should be_false
    overlay.input(7_u64, 640).clicks.should be_empty

    overlay.open
    overlay.enable_pointer(7_u64, 1024, 640).should be_true
    FakePointerCalls.events << {302_u32, 5.0_f32, 5.0_f32}
    overlay.input(7_u64, 640).clicks.should eq [Dashboard::Click.new(5.0, 635.0)]
  end
end

private def frame_form(current : -> Frame::Config, save : Proc(Frame::Config, String?)? = nil, version = "0.7.0", hooks = Frame::DashboardSettings::Hooks.new)
  Frame::DashboardSettings.new(
    current, settings_translate, save || ->(_updated : Frame::Config) { nil.as(String?) }, version, hooks)
end

private def frame_row(form : Frame::DashboardSettings, key : String) : Dashboard::Setting
  form.tabs.flat_map(&.settings).find { |setting| setting.key == key } || raise "行が無い: #{key}"
end

describe Frame::DashboardSettings do
  before_each { Runtime::I18n.locale = "ja" }

  it "タブを、PC 版の設定ウィンドウと同じ名前と順で並べる" do
    form = frame_form(-> { Frame::Config.new })

    form.tabs.map(&.label).should eq [
      "全般", "睡眠時の停止", "監視対象", "通知先", "PC 版からの中継", "既定の通知設定", "アプリ別ルール", "情報", "操作",
    ]
  end

  it "自動起動の入切は、保存を待たずに切り替える" do
    enabled = true.as(Bool?)
    asked = [] of Bool
    hooks = Frame::DashboardSettings::Hooks.new
    hooks.autostart = -> { enabled }
    hooks.on_set_autostart = ->(target : Bool) { asked << target; enabled = target; true }
    form = frame_form(-> { Frame::Config.new }, hooks: hooks)

    frame_row(form, "runtime.autostart").on.should be_true
    form.press("runtime.autostart", 0)
    asked.should eq [false]
    frame_row(form, "runtime.autostart").on.should be_false
    # 設定ファイルの項目ではないので、保存していない変更にはならない。
    form.bar.dirty.should be_false

    hooks.on_set_autostart = ->(_target : Bool) { false }
    form.press("runtime.autostart", 0)
    form.bar.message.should eq Runtime::I18n.t("dashboard.settings.frame.autostart_failed")
  end

  it "ユニットとして入っていなければ、自動起動は押せず、理由を出す" do
    asked = [] of Bool
    hooks = Frame::DashboardSettings::Hooks.new
    hooks.on_set_autostart = ->(target : Bool) { asked << target; true }
    form = frame_form(-> { Frame::Config.new }, hooks: hooks)

    frame_row(form, "runtime.autostart").on.should be_false
    form.press("runtime.autostart", 0)
    asked.should be_empty
    general = form.tabs.find!(&.key.==("general"))
    general.settings.map(&.label).should contain Runtime::I18n.t("dashboard.settings.frame.autostart_not_installed")
  end

  it "情報のタブに、更新の状態と、確認と実行のボタンを並べる" do
    checks = 0
    hooks = Frame::DashboardSettings::Hooks.new
    hooks.update_lines = -> { ["追っているチャンネル: test", "最後の確認: 2026-12-07 12:00"] }
    hooks.update_installed = -> { true }
    hooks.on_update_check = -> { checks += 1; nil }
    form = frame_form(-> { Frame::Config.new }, hooks: hooks)

    about = form.tabs.find!(&.key.==("about"))
    about.settings.map(&.label).should contain "追っているチャンネル: test"
    frame_row(form, "update.check").label.should eq Runtime::I18n.t("tray.menu.check_update")
    frame_row(form, "update.run").on.should be_true
    form.press("update.check", 0)
    checks.should eq 1
  end

  it "今すぐ更新は、続けて 2 回押したときだけ始める" do
    runs = 0
    hooks = Frame::DashboardSettings::Hooks.new
    hooks.update_installed = -> { true }
    hooks.on_update_run = -> { runs += 1; "始めた" }
    form = frame_form(-> { Frame::Config.new }, hooks: hooks)

    form.tabs
    form.press("update.run", 0)
    runs.should eq 0
    frame_row(form, "update.run").label.should eq Runtime::I18n.t("dashboard.settings.frame.update_confirm")

    # ほかを押したら、押す前へ戻す。
    form.press("runtime.relaying", 0)
    frame_row(form, "update.run").label.should eq Runtime::I18n.t("dashboard.settings.frame.update_run")
    form.press("update.run", 0)
    runs.should eq 0
    form.tabs
    form.press("update.run", 0)
    runs.should eq 1
    form.bar.message.should eq "始めた"
  end

  it "保存していない変更があれば、更新の確認も実行もせず、保存を促す" do
    checks = 0
    runs = 0
    hooks = Frame::DashboardSettings::Hooks.new
    hooks.update_installed = -> { true }
    hooks.on_update_check = -> { checks += 1; nil }
    hooks.on_update_run = -> { runs += 1; "" }
    form = frame_form(-> { Frame::Config.new }, hooks: hooks)

    form.tabs
    form.press("update_channel", 1)
    form.tabs
    form.press("update.check", 0)
    form.bar.message.should eq Runtime::I18n.t("dashboard.settings.pc.update_unsaved")
    form.tabs
    form.press("update.run", 0)
    form.tabs
    form.press("update.run", 0)
    checks.should eq 0
    runs.should eq 0
  end

  it "ユニットとして入っていないか、更新が進んでいる間は、今すぐ更新を押せない" do
    runs = 0
    busy = false
    installed = false
    hooks = Frame::DashboardSettings::Hooks.new
    hooks.update_installed = -> { installed }
    hooks.update_busy = -> { busy }
    hooks.update_checking = -> { busy }
    hooks.on_update_run = -> { runs += 1; "" }
    form = frame_form(-> { Frame::Config.new }, hooks: hooks)

    frame_row(form, "update.run").on.should be_false
    about = form.tabs.find!(&.key.==("about"))
    about.settings.map(&.label).should contain Runtime::I18n.t("dashboard.settings.frame.update_not_installed")

    installed = true
    busy = true
    frame_row(form, "update.run").on.should be_false
    frame_row(form, "update.check").on.should be_false
    frame_row(form, "update.check").label.should eq Runtime::I18n.t("dashboard.settings.frame.update_checking")
    form.press("update.run", 0)
    form.press("update.run", 0)
    runs.should eq 0
  end

  it "終了は、続けて 2 回押したときだけ行う" do
    quits = 0
    hooks = Frame::DashboardSettings::Hooks.new
    hooks.on_quit = -> { quits += 1; nil }
    form = frame_form(-> { Frame::Config.new }, hooks: hooks)

    frame_row(form, "runtime.quit").label.should eq Runtime::I18n.t("dashboard.settings.frame.quit")
    form.press("runtime.quit", 0)
    quits.should eq 0
    frame_row(form, "runtime.quit").label.should eq Runtime::I18n.t("dashboard.settings.frame.quit_confirm")
    form.bar.message.should eq Runtime::I18n.t("dashboard.settings.frame.quit_note")

    # ほかを押したら、押す前へ戻す。
    form.press("update.auto_update", 0)
    frame_row(form, "runtime.quit").label.should eq Runtime::I18n.t("dashboard.settings.frame.quit")
    form.press("runtime.quit", 0)
    quits.should eq 0

    form.press("runtime.quit", 0)
    quits.should eq 1
    form.bar.message.should eq Runtime::I18n.t("dashboard.settings.frame.quitting")
  end

  it "いまの値を並べる" do
    config = Frame::Config.new
    config.battery.low_percent = 25
    config.update.channel = "test"
    config.service_status.enabled = false
    config.desktop.serve = false
    form = frame_form(-> { config })

    low = frame_row(form, "battery.low_percent")
    low.value.should eq "25"
    low.kind.stepper?.should be_true
    frame_row(form, "update_channel").value.should eq "test: プレリリースも受け取る"
    frame_row(form, "sources.service_status.enabled").on.should be_false
    frame_row(form, "desktop.enabled").on.should be_true
    frame_row(form, "desktop.serve").on.should be_false
    frame_row(form, "xsoverlay.websocket_port").value.should eq "42070"
    frame_row(form, "defaults.title_template").value.should eq "{app_name}: {title}"
  end

  it "中継のポートとトークン、ダッシュボードの有効と無効は並べない" do
    keys = frame_form(-> { Frame::Config.new }).tabs.flat_map(&.settings).map(&.key)

    keys.should_not contain("relay.port")
    keys.should_not contain("relay.token")
    keys.should_not contain("dashboard.enabled")
  end

  it "URL を開くボタンは並べない" do
    keys = frame_form(-> { Frame::Config.new }).tabs.flat_map(&.settings).map(&.key)
    keys.any?(&.starts_with?("open.")).should be_false
  end

  it "押した値は下書きへ入るだけで、保存を押すまで渡さない" do
    current = Frame::Config.new
    saved = [] of Frame::Config
    form = frame_form(-> { current }, ->(updated : Frame::Config) { saved << updated; current = updated; nil.as(String?) })

    form.bar.dirty.should be_false
    form.tabs
    form.press("battery.low_percent", 1)
    form.press("relay.advertise", 0)
    form.input("relay.title_prefix", "[PC] ")
    saved.should be_empty
    current.battery.low_percent.should eq 20
    form.bar.dirty.should be_true
    frame_row(form, "battery.low_percent").value.should eq "25"

    form.press(Dashboard::SETTINGS_SAVE, 0)
    saved.size.should eq 1
    saved[0].battery.low_percent.should eq 25
    saved[0].relay.advertise.should be_false
    # 末尾の空白は件名との区切りなので、削らない。
    saved[0].relay.title_prefix.should eq "[PC] "
    form.bar.dirty.should be_false
    form.bar.message.should eq Runtime::I18n.t("settings.dialog.saved_body")
  end

  it "画面に無い項目は、保存しても元の値のままにする" do
    current = Frame::Config.new
    current.relay.token = "abcdefghijklmnop"
    current.relay.port = 50000
    current.dashboard.openvr_library_path = "/opt/x/libopenvr_api.so"
    saved = [] of Frame::Config
    form = frame_form(-> { current }, ->(updated : Frame::Config) { saved << updated; nil.as(String?) })
    form.tabs
    form.press("desktop.enabled", 0)
    form.press(Dashboard::SETTINGS_SAVE, 0)

    saved[0].relay.token.should eq "abcdefghijklmnop"
    saved[0].relay.port.should eq 50000
    saved[0].dashboard.openvr_library_path.should eq "/opt/x/libopenvr_api.so"
    saved[0].desktop.enabled.should be_false
  end

  it "取り消すと、いまの設定へ戻る" do
    current = Frame::Config.new
    form = frame_form(-> { current })
    form.tabs
    form.press("battery.enabled", 0)
    form.press(Dashboard::SETTINGS_DISCARD, 0)

    form.bar.dirty.should be_false
    frame_row(form, "battery.enabled").on.should be_true
  end

  it "保存できなかったら、理由を出して下書きを残す" do
    current = Frame::Config.new
    form = frame_form(-> { current }, ->(_updated : Frame::Config) { "書けません".as(String?) })
    form.tabs
    form.press("battery.enabled", 0)
    form.press(Dashboard::SETTINGS_SAVE, 0)

    form.bar.message.should eq "書けません"
    form.bar.dirty.should be_true
  end

  it "検証を通らない値は保存へ渡さず、理由を出す" do
    saved = [] of Frame::Config
    form = frame_form(-> { Frame::Config.new }, ->(updated : Frame::Config) { saved << updated; nil.as(String?) })
    form.tabs
    form.input("sleep.schedule.start", "25:00")
    form.press(Dashboard::SETTINGS_SAVE, 0)

    saved.should be_empty
    form.bar.message.should contain "保存できません"
    form.bar.message.should contain "sleep.schedule.start"
  end

  it "残量は 1 回目を 2 回目より上に保つ。キーボードで打った値も範囲へ寄せ、数でない入力は知らせる" do
    form = frame_form(-> { Frame::Config.new })
    form.tabs

    form.input("battery.low_percent", " 33 ")
    frame_row(form, "battery.low_percent").value.should eq "33"
    form.input("battery.critical_percent", "90")
    frame_row(form, "battery.critical_percent").value.should eq "32"
    form.input("battery.low_percent", "5")
    frame_row(form, "battery.low_percent").value.should eq "33"

    form.input("battery.low_percent", "たくさん")
    frame_row(form, "battery.low_percent").value.should eq "33"
    form.bar.message.should contain "たくさん"
  end

  it "アプリ別ルールを足して保存できる" do
    saved = [] of Frame::Config
    hooks = Frame::DashboardSettings::Hooks.new
    hooks.observed_apps = -> { {"vesktop" => "Vesktop"} }
    form = frame_form(-> { Frame::Config.new }, ->(updated : Frame::Config) { saved << updated; nil.as(String?) }, hooks: hooks)
    form.tabs
    form.press("rule.add", 0)
    form.tabs
    form.press("rule.apply_observed", 0)
    form.tabs
    form.press("rule.timeout", 0)
    form.tabs
    form.input("rule.timeout", "4")
    form.input("filter.apps", "org.kde.spectacle\n")
    form.press(Dashboard::SETTINGS_SAVE, 0)

    saved.size.should eq 1
    saved[0].rules.size.should eq 1
    saved[0].rules[0].match_app_id.should eq "vesktop"
    saved[0].rules[0].timeout.should eq 4.0
    saved[0].filter.apps.should eq ["org.kde.spectacle"]
  end

  it "テスト通知は、保存せずに編集中の既定の通知設定で送る" do
    sent = [] of Config::Resolved
    saved = [] of Frame::Config
    hooks = Frame::DashboardSettings::Hooks.new
    hooks.on_send_test = ->(resolved : Config::Resolved) { sent << resolved; nil }
    form = frame_form(-> { Frame::Config.new }, ->(updated : Frame::Config) { saved << updated; nil.as(String?) }, hooks: hooks)
    form.tabs
    form.input("defaults.sound", "warning")
    form.press("action.test", 0)

    saved.should be_empty
    sent.size.should eq 1
    sent[0].sound.should eq "warning"
  end

  it "一時停止とおやすみモードは、保存を待たずに頼む" do
    pressed = [] of String
    hooks = Frame::DashboardSettings::Hooks.new
    hooks.on_toggle_pause = -> { pressed << "pause"; nil }
    hooks.on_toggle_sleep = -> { pressed << "sleep"; nil }
    hooks.relaying = -> { false }
    form = frame_form(-> { Frame::Config.new }, hooks: hooks)

    frame_row(form, "runtime.relaying").on.should be_false
    form.press("runtime.relaying", 0)
    form.press("runtime.sleeping", 0)
    pressed.should eq ["pause", "sleep"]
    form.bar.dirty.should be_false
  end

  it "編集していない間は、外で変わった設定を映す" do
    current = Frame::Config.new
    form = frame_form(-> { current })
    form.tabs

    changed = Frame::Config.new
    changed.battery.low_percent = 40
    current = changed
    frame_row(form, "battery.low_percent").value.should eq "40"
  end

  it "編集中に外で設定が変わったら、下書きを残して知らせる" do
    current = Frame::Config.new
    form = frame_form(-> { current })
    form.tabs
    form.press("battery.enabled", 0)

    changed = Frame::Config.new
    changed.battery.low_percent = 40
    current = changed
    frame_row(form, "battery.enabled").on.should be_false
    form.bar.message.should eq Runtime::I18n.t("settings.external_change")
  end

  it "どのタブの行も、どこかの枚に出て押せる" do
    form = frame_form(-> { Frame::Config.new }, version: "0.7.0-test1")
    form.tabs
    form.press("rule.add", 0)
    view = settings_view
    snapshot = settings_snapshot(tabs: form.tabs).copy_with(settings_bar: form.bar)
    snapshot.settings.each do |tab|
      actions = [] of String
      view.sheet_count(Dashboard::SettingsSpecCanvas.new, snapshot, tab.key).times do |index|
        view.render(Dashboard::SettingsSpecCanvas.new, snapshot, Dashboard::Page::Settings, tab.key, index).each do |hit|
          (hit.y >= 0 && hit.y + hit.h <= Dashboard::View::HEIGHT).should be_true
          actions << hit.action
        end
      end
      tab.settings.each do |setting|
        next if setting.kind.heading? || setting.kind.note?
        next if setting.kind.button? && !setting.on
        next if setting.kind.text? && setting.edit.nil?
        reachable = actions.any? do |action|
          action == setting.key || action == "edit:#{setting.key}" || action.starts_with?("set:#{setting.key}:")
        end
        reachable.should be_true
      end
    end
  end
end

private def bar_snapshot(settings : Array(Dashboard::Setting), dirty : Bool = false, message : String = "")
  settings_snapshot(settings).copy_with(settings_bar: Dashboard::SettingsBar.new(
    message: message, dirty: dirty,
    buttons: [
      Dashboard::Setting.new("action.test", "テスト通知を送信", Dashboard::SettingKind::Button, on: true),
      Dashboard::Setting.new(Dashboard::SETTINGS_SAVE, "保存", Dashboard::SettingKind::Button, value: "primary", on: true),
    ]))
end

private def many_settings(count : Int32) : Array(Dashboard::Setting)
  Array.new(count) { |index| Dashboard::Setting.new("row.#{index}", "項目 #{index}", Dashboard::SettingKind::Toggle) }
end

describe "設定のページの文字入力とページ送り" do
  before_each { Runtime::I18n.locale = "ja" }

  it "文字を打つ行は、行のどこを押してもキーボードを頼む。打てない行に押せる場所は無い" do
    settings = [
      Dashboard::Setting.new("host", "ホスト名", Dashboard::SettingKind::Text, value: "localhost", edit: "localhost"),
      Dashboard::Setting.new("locked", "固定の表示時間", Dashboard::SettingKind::Text, value: "1.0"),
    ]
    hits = settings_view.render(Dashboard::SettingsSpecCanvas.new, settings_snapshot(settings), Dashboard::Page::Settings)

    hits.count(&.action.==("edit:host")).should eq 2
    hits.any?(&.action.includes?("locked")).should be_false
  end

  it "数値の行は、左右のボタンのほかに、値を押すとキーボードを頼む" do
    settings = [Dashboard::Setting.new("port", "ポート", Dashboard::SettingKind::Stepper, value: "42070", edit: "42070")]
    hits = settings_view.render(Dashboard::SettingsSpecCanvas.new, settings_snapshot(settings), Dashboard::Page::Settings)

    hits.map(&.action).should contain "set:port:-1"
    hits.map(&.action).should contain "set:port:1"
    hits.map(&.action).should contain "edit:port"
  end

  it "上書きの行は、チェックの側で入と切を替え、欄の側でキーボードを頼む。切の間は打てない" do
    on = [Dashboard::Setting.new("rule.icon", "アイコン", Dashboard::SettingKind::Optional, value: "app", on: true, edit: "app")]
    off = [Dashboard::Setting.new("rule.icon", "アイコン", Dashboard::SettingKind::Optional)]
    view = settings_view

    view.render(Dashboard::SettingsSpecCanvas.new, settings_snapshot(on), Dashboard::Page::Settings)
      .map(&.action).should contain "edit:rule.icon"
    actions = view.render(Dashboard::SettingsSpecCanvas.new, settings_snapshot(off), Dashboard::Page::Settings).map(&.action)
    actions.should contain "set:rule.icon:0"
    actions.should_not contain "edit:rule.icon"
  end

  it "押せないボタンに押せる場所は無い。tab: で始まるボタンはタブへ移る" do
    settings = [
      Dashboard::Setting.new("steamvr.register", "登録", Dashboard::SettingKind::Button),
      Dashboard::Setting.new("open.page", "ページを開く", Dashboard::SettingKind::Button, on: true),
      Dashboard::Setting.new("tab:health", "システムヘルスを開く", Dashboard::SettingKind::Button, on: true),
    ]
    actions = settings_view.render(Dashboard::SettingsSpecCanvas.new, settings_snapshot(settings), Dashboard::Page::Settings).map(&.action)

    actions.should_not contain "set:steamvr.register:0"
    actions.should contain "set:open.page:0"
    actions.count(&.==("tab:health")).should eq 1
  end

  it "1 画面に収まらない行は枚に分け、どの行もどこかの枚に出す" do
    view = settings_view
    snapshot = settings_snapshot(many_settings(25))
    sheets = view.sheet_count(Dashboard::SettingsSpecCanvas.new, snapshot)
    sheets.should be > 1

    seen = [] of String
    sheets.times do |index|
      hits = view.render(Dashboard::SettingsSpecCanvas.new, snapshot, Dashboard::Page::Settings, nil, index)
      hits.each do |hit|
        (hit.y >= 0 && hit.y + hit.h <= Dashboard::View::HEIGHT).should be_true
        seen << hit.action if hit.action.starts_with?("set:row.")
      end
      # 端の枚では、その先へ送るボタンを出さない。
      hits.any?(&.action.==("scroll:#{index - 1}")).should eq(index > 0)
      hits.any?(&.action.==("scroll:#{index + 1}")).should eq(index < sheets - 1)
    end
    seen.sort.should eq many_settings(25).map { |setting| "set:#{setting.key}:0" }.sort
  end

  it "見出しは、続く行と同じ枚へ置く" do
    view = settings_view
    settings = many_settings(8) + [
      Dashboard::Setting.new("", "まとまり", Dashboard::SettingKind::Heading),
      Dashboard::Setting.new("tail", "最後の行", Dashboard::SettingKind::Toggle),
    ]
    snapshot = settings_snapshot(settings)
    canvas = Dashboard::SettingsSpecCanvas.new
    view.render(canvas, snapshot, Dashboard::Page::Settings, nil, 1)

    canvas.texts.should contain "まとまり"
    canvas.texts.should contain "最後の行"
  end

  it "長い説明は折り返して、すべての字を出す" do
    text = "あ" * 160
    canvas = Dashboard::SettingsSpecCanvas.new
    settings_view.render(canvas, settings_snapshot([Dashboard::Setting.new("", text, Dashboard::SettingKind::Note)]), Dashboard::Page::Settings)

    lines = canvas.texts.select(&.starts_with?("あ"))
    lines.size.should be > 1
    lines.join.should eq text
  end

  it "下の帯にボタンと文を出す。画面の側の知らせがあれば、そちらを出す" do
    view = settings_view
    canvas = Dashboard::SettingsSpecCanvas.new
    hits = view.render(canvas, bar_snapshot(sample_settings, message: "保存しました"), Dashboard::Page::Settings)
    hits.map(&.action).should contain "set:action.save:0"
    hits.map(&.action).should contain "set:action.test:0"
    canvas.texts.should contain "保存しました"

    canvas = Dashboard::SettingsSpecCanvas.new
    view.render(canvas, bar_snapshot(sample_settings, message: "保存しました"), Dashboard::Page::Settings, nil, 0, "破棄しますか")
    canvas.texts.should contain "破棄しますか"
    canvas.texts.should_not contain "保存しました"
  end
end

describe "設定のページの進め方" do
  before_each { Runtime::I18n.locale = "ja" }

  it "欄を押すとキーボードを出し、完了で打った文字を渡す" do
    overlay = PointerOverlay.new
    typed = [] of {String, String}
    settings = [Dashboard::Setting.new("host", "ホスト名", Dashboard::SettingKind::Text, value: "localhost", edit: "localhost")]
    usecase = Dashboard::Usecase.new(overlay, settings_view, "KxNotifyUtils",
      -> { Dashboard::SettingsSpecCanvas.new.as(Dashboard::Canvas?) }, -> { settings_snapshot(settings) },
      input: ->(key : String, text : String) { typed << {key, text}; nil })
    now = Time.instant
    usecase.tick(now)
    usecase.act(Dashboard::View::ACTION_OPEN_SETTINGS)
    usecase.tick(now + 2.seconds)

    page = settings_view.render(Dashboard::SettingsSpecCanvas.new, settings_snapshot(settings), Dashboard::Page::Settings)
    overlay.pending << center(hit_for(page, "edit:host"))
    usecase.tick(now + 2100.milliseconds)
    overlay.keyboards.should eq [{"ホスト名", "localhost", false}]
    usecase.editing.should eq "host"

    overlay.typed = "frame.local"
    overlay.keyboard_closed = true
    usecase.tick(now + 2200.milliseconds)
    typed.should eq [{"host", "frame.local"}]
    usecase.editing.should be_nil
  end

  it "完了を押さずにキーボードを閉じたら、何も渡さない" do
    overlay = PointerOverlay.new
    typed = [] of {String, String}
    settings = [Dashboard::Setting.new("host", "ホスト名", Dashboard::SettingKind::Text, value: "a", edit: "a")]
    usecase = Dashboard::Usecase.new(overlay, settings_view, "KxNotifyUtils",
      -> { Dashboard::SettingsSpecCanvas.new.as(Dashboard::Canvas?) }, -> { settings_snapshot(settings) },
      input: ->(key : String, text : String) { typed << {key, text}; nil })
    now = Time.instant
    usecase.tick(now)
    usecase.act("edit:host")
    usecase.editing.should eq "host"

    overlay.keyboard_closed = true
    usecase.tick(now + 100.milliseconds)
    usecase.editing.should be_nil

    # あとから届いた文字は、どの欄のものか分からないので捨てる。
    overlay.typed = "遅れて届いた"
    usecase.tick(now + 200.milliseconds)
    typed.should be_empty
  end

  it "打てない行と、知らない行では、キーボードを出さない" do
    overlay = PointerOverlay.new
    settings = [Dashboard::Setting.new("locked", "固定", Dashboard::SettingKind::Text, value: "1.0")]
    usecase = Dashboard::Usecase.new(overlay, settings_view, "KxNotifyUtils",
      -> { Dashboard::SettingsSpecCanvas.new.as(Dashboard::Canvas?) }, -> { settings_snapshot(settings) })
    usecase.tick

    usecase.act("edit:locked")
    usecase.act("edit:unknown")
    overlay.keyboards.should be_empty
    usecase.editing.should be_nil
  end

  it "枚を送ると描き直し、タブを替えると先頭の枚へ戻る" do
    overlay = PointerOverlay.new
    tabs = [
      Dashboard::SettingsTab.new("first", "最初", many_settings(25)),
      Dashboard::SettingsTab.new("second", "次", sample_settings),
    ]
    usecase = Dashboard::Usecase.new(overlay, settings_view, "KxNotifyUtils",
      -> { Dashboard::SettingsSpecCanvas.new.as(Dashboard::Canvas?) }, -> { settings_snapshot(tabs: tabs) })
    now = Time.instant
    usecase.tick(now)
    usecase.act(Dashboard::View::ACTION_OPEN_SETTINGS)
    usecase.tick(now + 2.seconds)
    frames = overlay.frames

    page = settings_view.render(Dashboard::SettingsSpecCanvas.new, settings_snapshot(tabs: tabs), Dashboard::Page::Settings)
    overlay.pending << center(hit_for(page, "scroll:1"))
    usecase.tick(now + 2100.milliseconds)
    usecase.scroll.should eq 1
    overlay.frames.should eq frames + 1

    usecase.act("tab:second")
    usecase.scroll.should eq 0
  end

  it "保存していない変更があるまま戻ろうとしたら、いちどは知らせるだけにし、もういちど押すと捨てて戻る" do
    overlay = PointerOverlay.new
    changes = [] of {String, Int32}
    canvases = [] of Dashboard::SettingsSpecCanvas
    usecase = Dashboard::Usecase.new(overlay, settings_view, "KxNotifyUtils",
      -> { canvas = Dashboard::SettingsSpecCanvas.new; canvases << canvas; canvas.as(Dashboard::Canvas?) },
      -> { bar_snapshot(sample_settings, dirty: true) },
      change: ->(key : String, direction : Int32) { changes << {key, direction}; nil })
    now = Time.instant
    usecase.tick(now)
    usecase.act(Dashboard::View::ACTION_OPEN_SETTINGS)
    usecase.tick(now + 2.seconds)

    usecase.act(Dashboard::View::ACTION_CLOSE_SETTINGS)
    usecase.page.settings?.should be_true
    changes.should be_empty
    usecase.tick(now + 4.seconds)
    canvases.last.texts.should contain Runtime::I18n.t("dashboard.settings.unsaved_close")

    usecase.act(Dashboard::View::ACTION_CLOSE_SETTINGS)
    usecase.page.status?.should be_true
    changes.should eq [{Dashboard::SETTINGS_DISCARD, 0}]
  end

  it "知らせたあとにほかの操作をしたら、戻るときにもういちど知らせる" do
    changes = [] of {String, Int32}
    usecase = Dashboard::Usecase.new(PointerOverlay.new, settings_view, "KxNotifyUtils",
      -> { Dashboard::SettingsSpecCanvas.new.as(Dashboard::Canvas?) }, -> { bar_snapshot(sample_settings, dirty: true) },
      change: ->(key : String, direction : Int32) { changes << {key, direction}; nil })
    usecase.act(Dashboard::View::ACTION_OPEN_SETTINGS)

    usecase.act(Dashboard::View::ACTION_CLOSE_SETTINGS)
    usecase.act("set:a.toggle:0")
    usecase.act(Dashboard::View::ACTION_CLOSE_SETTINGS)
    usecase.page.settings?.should be_true
    changes.should eq [{"a.toggle", 0}]
  end

  it "変更が無ければ、戻るボタンですぐ戻る" do
    changes = [] of {String, Int32}
    usecase = Dashboard::Usecase.new(PointerOverlay.new, settings_view, "KxNotifyUtils",
      -> { Dashboard::SettingsSpecCanvas.new.as(Dashboard::Canvas?) }, -> { bar_snapshot(sample_settings) },
      change: ->(key : String, direction : Int32) { changes << {key, direction}; nil })
    usecase.act(Dashboard::View::ACTION_OPEN_SETTINGS)
    usecase.act(Dashboard::View::ACTION_CLOSE_SETTINGS)

    usecase.page.status?.should be_true
    changes.should be_empty
  end
end

private def detail_rows
  at = Time.local(2026, 12, 6, 21, 34, 0)
  [
    Dashboard::Row.new(at, "Discord", Dashboard::Tone::Accent, "新しいメッセージ", "12", "こんにちは。\n明日の件です。"),
    Dashboard::Row.new(at, "VRChat", Dashboard::Tone::Ng, "フレンドがオンライン", "11", ""),
    Dashboard::Row.new(at, "PC", Dashboard::Tone::Accent, "番号の無い通知"),
  ]
end

private def detail_snapshot(rows = detail_rows)
  Dashboard::Snapshot.new(version: "1.2.3", cards: [] of Dashboard::Card, note: "", rows: rows)
end

describe "通知の内容のページ" do
  before_each { Runtime::I18n.locale = "ja" }

  it "一覧の行は、名前のある通知だけ押せる" do
    hits = settings_view.render(Dashboard::SettingsSpecCanvas.new, detail_snapshot)
    hits.map(&.action).should eq ["row:12", "row:11"]
  end

  it "件名と本文を折り返してすべて出し、戻るボタンを置く" do
    canvas = Dashboard::SettingsSpecCanvas.new
    row = detail_rows[0].copy_with(body: "あ" * 150 + "\n最後の行")
    hits = settings_view.render(canvas, detail_snapshot, Dashboard::Page::Detail, detail: row)

    hits.map(&.action).should eq [Dashboard::View::ACTION_CLOSE_DETAIL]
    canvas.texts.should contain "通知の内容"
    canvas.texts.should contain "21:34"
    canvas.texts.should contain "Discord"
    canvas.texts.should contain "新しいメッセージ"
    canvas.texts.should contain "最後の行"
    canvas.texts.select(&.starts_with?("あ")).join.should eq "あ" * 150
  end

  it "一覧では件名を 1 行にし、内容のページでは切らずにすべて出す" do
    title = "一行目\n" + "長" * 300
    rows = [detail_rows[0].copy_with(title: title)]
    list = Dashboard::SettingsSpecCanvas.new
    settings_view.render(list, detail_snapshot(rows))
    list.texts.any?(&.starts_with?("一行目 長")).should be_true

    page = Dashboard::SettingsSpecCanvas.new
    settings_view.render(page, detail_snapshot(rows), Dashboard::Page::Detail, detail: rows[0])
    page.texts.should contain "一行目"
    page.texts.select(&.starts_with?("長")).join.should eq "長" * 300
  end

  it "件名は太字の幅で折り返し、右端からはみ出さない" do
    row = detail_rows[0].copy_with(title: "W" * 300)
    canvas = Dashboard::BoldWideSpecCanvas.new
    settings_view.render(canvas, detail_snapshot([row]), Dashboard::Page::Detail, detail: row)
    lines = canvas.texts.select(&.starts_with?("W"))
    lines.join.should eq "W" * 300
    limit = Dashboard::View::WIDTH - Dashboard::View::MARGIN * 2
    lines.each { |line| canvas.text_width(line, Dashboard::View::BODY_SIZE, bold: true).should be <= limit }
  end

  it "改行の無い長い本文でも、測る字数は本文の長さに比例する程度に収まる" do
    canvas = Dashboard::CountingSpecCanvas.new
    body = "あ" * 20_000
    row = detail_rows[0].copy_with(body: body)
    view = settings_view
    sheets = view.detail_sheet_count(canvas, row)
    # 1 行ごとに残りの全文を測ると、測る字数は本文の長さの二乗に近づく（この長さなら億の桁になる）。
    canvas.measured.should be < body.size * 40

    # 枚を送っても、折り返し直さない。
    before = canvas.measured
    view.render(canvas, detail_snapshot, Dashboard::Page::Detail, nil, sheets - 1, "", row)
    (canvas.measured - before).should be < 2_000
    canvas.texts.select(&.starts_with?("あ")).should_not be_empty
  end

  it "本文が無い通知では、無いことを出す" do
    canvas = Dashboard::SettingsSpecCanvas.new
    settings_view.render(canvas, detail_snapshot, Dashboard::Page::Detail, detail: detail_rows[1])
    canvas.texts.should contain Runtime::I18n.t("dashboard.detail.no_body")
  end

  it "1 画面に収まらない本文は枚に分け、すべての行をどこかの枚に出す" do
    view = settings_view
    body = Array.new(40) { |index| "行 #{index}" }.join("\n")
    row = detail_rows[0].copy_with(body: body)
    sheets = view.detail_sheet_count(Dashboard::SettingsSpecCanvas.new, row)
    sheets.should be > 1

    seen = [] of String
    sheets.times do |index|
      canvas = Dashboard::SettingsSpecCanvas.new
      hits = view.render(canvas, detail_snapshot, Dashboard::Page::Detail, nil, index, "", row)
      seen.concat(canvas.texts.select(&.starts_with?("行 ")))
      hits.any?(&.action.==("scroll:#{index - 1}")).should eq(index > 0)
      hits.any?(&.action.==("scroll:#{index + 1}")).should eq(index < sheets - 1)
      hits.each { |hit| (hit.y >= 0 && hit.y + hit.h <= Dashboard::View::HEIGHT).should be_true }
    end
    seen.should eq body.lines
  end

  it "開く通知を渡されなければ、状態のページを出す" do
    hits = settings_view.render(Dashboard::SettingsSpecCanvas.new, detail_snapshot, Dashboard::Page::Detail)
    hits.map(&.action).should contain "row:12"
  end

  it "行を押すと内容のページへ移り、戻るボタンで一覧へ戻る" do
    overlay = PointerOverlay.new
    usecase = Dashboard::Usecase.new(overlay, settings_view, "KxNotifyUtils",
      -> { Dashboard::SettingsSpecCanvas.new.as(Dashboard::Canvas?) }, -> { detail_snapshot })
    now = Time.instant
    usecase.tick(now)
    frames = overlay.frames

    status = settings_view.render(Dashboard::SettingsSpecCanvas.new, detail_snapshot)
    overlay.pending << center(hit_for(status, "row:11"))
    usecase.tick(now + 100.milliseconds)
    usecase.page.detail?.should be_true
    usecase.detail.try(&.title).should eq "フレンドがオンライン"
    overlay.frames.should eq frames + 1

    page = settings_view.render(Dashboard::SettingsSpecCanvas.new, detail_snapshot, Dashboard::Page::Detail, detail: detail_rows[1])
    overlay.pending << center(hit_for(page, Dashboard::View::ACTION_CLOSE_DETAIL))
    usecase.tick(now + 200.milliseconds)
    usecase.page.status?.should be_true
    usecase.detail.should be_nil
    overlay.frames.should eq frames + 2
  end

  it "開いている通知が一覧から流れて消えても、内容を出し続ける" do
    canvases = [] of Dashboard::SettingsSpecCanvas
    rows = detail_rows
    usecase = Dashboard::Usecase.new(PointerOverlay.new, settings_view, "KxNotifyUtils",
      -> { canvas = Dashboard::SettingsSpecCanvas.new; canvases << canvas; canvas.as(Dashboard::Canvas?) },
      -> { detail_snapshot(rows) })
    now = Time.instant
    usecase.tick(now)
    usecase.act("row:12")

    rows = [Dashboard::Row.new(Time.local, "Slack", Dashboard::Tone::Accent, "別の通知", "13", "")]
    usecase.tick(now + 2.seconds)
    usecase.page.detail?.should be_true
    canvases.last.texts.should contain "新しいメッセージ"
    canvases.last.texts.should_not contain "別の通知"
  end

  it "一覧に無い名前と、空の名前では何もしない" do
    usecase = Dashboard::Usecase.new(PointerOverlay.new, settings_view, "KxNotifyUtils",
      -> { Dashboard::SettingsSpecCanvas.new.as(Dashboard::Canvas?) }, -> { detail_snapshot })
    usecase.tick
    usecase.act("row:999")
    usecase.act("row:")
    usecase.page.status?.should be_true
  end

  it "本文の枚を送れる。開き直すと先頭の枚から出す" do
    usecase = Dashboard::Usecase.new(PointerOverlay.new, settings_view, "KxNotifyUtils",
      -> { Dashboard::SettingsSpecCanvas.new.as(Dashboard::Canvas?) }, -> { detail_snapshot })
    usecase.tick
    usecase.act("row:12")
    usecase.act("scroll:1")
    usecase.scroll.should eq 1
    usecase.act(Dashboard::View::ACTION_CLOSE_DETAIL)
    usecase.act("row:11")
    usecase.scroll.should eq 0
  end
end

describe "直近の通知の内容" do
  before_each { Runtime::I18n.locale = "ja" }

  it "Frame 版は、通知ごとに番号を振り、本文を行へ載せる" do
    recent = Dashboard::Recent.new
    recent.add("一つ目", Dashboard::RecentEntry::Origin::Pc, body: "PC から来た本文")
    recent.add("二つ目", Dashboard::RecentEntry::Origin::Frame, label: "KxNotifyUtils", body: "Frame の本文")
    state = Dashboard::FrameState.new(
      version: "1", xsoverlay_connected: true, notifying: Dashboard::FrameState::Notifying::Running,
      relay_enabled: true, relay_listening: true, relay_port: 1, pc_clients: 0,
      battery: nil, suppressing: false, recent: recent.entries.dup)
    rows = Dashboard::FramePresenter.new(settings_translate).snapshot(state).rows

    rows.map(&.body).should eq ["Frame の本文", "PC から来た本文"]
    rows.map(&.key).uniq.size.should eq 2
    rows.none?(&.key.empty?).should be_true
  end

  it "中継のメッセージから、件名と本文を取り出す" do
    data = {"title" => "件名", "content" => "本文"}.to_json
    text = {"sender" => "x", "target" => "xsoverlay", "command" => FrameRelay::NOTIFICATION_COMMAND, "jsonData" => data}.to_json
    FrameRelay::Filter.notification(text).should eq({"件名", "本文"})

    data = {"title" => "件名だけ"}.to_json
    text = {"command" => FrameRelay::NOTIFICATION_COMMAND, "jsonData" => data}.to_json
    FrameRelay::Filter.notification(text).should eq({"件名だけ", ""})
    FrameRelay::Filter.notification_title(text).should eq "件名だけ"
    FrameRelay::Filter.notification(%({"command": "Other"})).should be_nil
    FrameRelay::Filter.notification("{ broken").should be_nil
  end
end

# 中で送れる欄に出す、行ごとに見分けられる長い文。
private def document_text(lines : Int32) : String
  Array.new(lines) { |index| "表記 #{index}" }.join("\n")
end

private def document_tabs(lines : Int32 = 60, before : Int32 = 0) : Array(Dashboard::SettingsTab)
  rows = many_settings(before)
  rows << Dashboard::Setting.new("", "ライセンス", Dashboard::SettingKind::Heading)
  rows << Dashboard::Setting.new("", document_text(lines), Dashboard::SettingKind::Document)
  [
    Dashboard::SettingsTab.new("first", "最初", rows),
    Dashboard::SettingsTab.new("second", "次", sample_settings),
  ]
end

private def document_render(view : Dashboard::View, tabs : Array(Dashboard::SettingsTab), inner : Int32 = 0, sheet : Int32 = 0)
  canvas = Dashboard::SettingsSpecCanvas.new
  hits = view.render(canvas, bar_snapshot([] of Dashboard::Setting).copy_with(settings: tabs), Dashboard::Page::Settings, "first", sheet, inner: inner)
  {canvas.texts.select(&.starts_with?("表記 ")), hits}
end

describe "設定のページの、中で送れる欄" do
  before_each { Runtime::I18n.locale = "ja" }

  it "文を先頭から欄に入るだけ出し、下へ送るボタンだけを押せる" do
    view = settings_view
    shown, hits = document_render(view, document_tabs)

    shown.first.should eq "表記 0"
    shown.size.should be < 60
    shown.should eq Array.new(shown.size) { |index| "表記 #{index}" }
    # 1 回で、見えている行数より 1 行少なく送る。前の画面の最後の行が、次の画面の先頭に残る。
    hits.map(&.action).select(&.starts_with?("inner:")).should eq ["inner:#{shown.size - 1}"]
    view.document.should eq Dashboard::View::DocumentState.new(0, 60 - shown.size)
    # 枚は 1 つなので、枚送りは出ない。
    hits.any?(&.action.starts_with?("scroll:")).should be_false
  end

  it "途中では上下どちらへも送れ、終わりでは上へだけ送れる" do
    view = settings_view
    visible = document_render(view, document_tabs)[0].size
    step = visible - 1

    shown, hits = document_render(view, document_tabs, inner: step)
    shown.first.should eq "表記 #{step}"
    hits.map(&.action).select(&.starts_with?("inner:")).should eq ["inner:0", "inner:#{step * 2}"]

    last = 60 - visible
    shown, hits = document_render(view, document_tabs, inner: 9999)
    shown.first.should eq "表記 #{last}"
    shown.last.should eq "表記 59"
    hits.map(&.action).select(&.starts_with?("inner:")).should eq ["inner:#{last - step}"]
    view.document.should eq Dashboard::View::DocumentState.new(last, last)
  end

  it "欄に収まる文では、送るボタンを出さない" do
    view = settings_view
    shown, hits = document_render(view, document_tabs(lines: 3))

    shown.should eq ["表記 0", "表記 1", "表記 2"]
    hits.any?(&.action.starts_with?("inner:")).should be_false
    view.document.should eq Dashboard::View::DocumentState.new(0, 0)
  end

  it "残りの高さが足りなければ、見出しごと次の枚へ送る" do
    view = settings_view
    tabs = document_tabs(before: 7)
    snapshot = settings_snapshot(tabs: tabs)
    view.sheet_count(Dashboard::SettingsSpecCanvas.new, snapshot, "first").should eq 2

    canvas = Dashboard::SettingsSpecCanvas.new
    view.render(canvas, snapshot, Dashboard::Page::Settings, "first", 0)
    canvas.texts.should_not contain "ライセンス"
    view.document.should be_nil

    canvas = Dashboard::SettingsSpecCanvas.new
    view.render(canvas, snapshot, Dashboard::Page::Settings, "first", 1)
    canvas.texts.should contain "ライセンス"
    canvas.texts.should contain "表記 0"
  end

  it "欄の無い画面を描いたら、欄の様子を持ち越さない" do
    view = settings_view
    document_render(view, document_tabs)
    view.document.should_not be_nil
    view.render(Dashboard::SettingsSpecCanvas.new, settings_snapshot(tabs: document_tabs), Dashboard::Page::Status)
    view.document.should be_nil
  end
end

describe "中で送れる欄を送る操作" do
  before_each { Runtime::I18n.locale = "ja" }

  it "送るボタンで送り、保存では位置を保ち、タブを替えると先頭へ戻る" do
    overlay = PointerOverlay.new
    tabs = document_tabs
    snapshot = bar_snapshot([] of Dashboard::Setting).copy_with(settings: tabs)
    usecase = Dashboard::Usecase.new(overlay, settings_view, "KxNotifyUtils",
      -> { Dashboard::SettingsSpecCanvas.new.as(Dashboard::Canvas?) }, -> { snapshot })
    now = Time.instant
    usecase.tick(now)
    usecase.act(Dashboard::View::ACTION_OPEN_SETTINGS)
    usecase.tick(now + 2.seconds)
    frames = overlay.frames

    page = settings_view.render(Dashboard::SettingsSpecCanvas.new, snapshot, Dashboard::Page::Settings)
    down = page.find!(&.action.starts_with?("inner:"))
    overlay.pending << center(down)
    usecase.tick(now + 2100.milliseconds)
    usecase.inner.should eq down.action.lchop("inner:").to_i
    usecase.inner.should be > 0
    overlay.frames.should eq frames + 1

    moved = usecase.inner
    usecase.act(Dashboard::View.set_action(Dashboard::SETTINGS_SAVE, 0))
    usecase.inner.should eq moved

    usecase.act("tab:second")
    usecase.inner.should eq 0
  end

  it "スティックで送った量だけ動かし、欄の端で止める" do
    overlay = PointerOverlay.new
    snapshot = settings_snapshot(tabs: document_tabs)
    view = settings_view
    usecase = Dashboard::Usecase.new(overlay, view, "KxNotifyUtils",
      -> { Dashboard::SettingsSpecCanvas.new.as(Dashboard::Canvas?) }, -> { snapshot })
    now = Time.instant
    usecase.tick(now)
    usecase.act(Dashboard::View::ACTION_OPEN_SETTINGS)
    usecase.tick(now + 2.seconds)
    last = view.document.not_nil!.last
    frames = overlay.frames

    # 負は下（先）へ送る向きである。
    overlay.scrolled = -1.0
    usecase.tick(now + 2100.milliseconds)
    usecase.inner.should eq Dashboard::Usecase::SCROLL_LINES
    overlay.frames.should eq frames + 1

    overlay.scrolled = 2.0
    usecase.tick(now + 2200.milliseconds)
    usecase.inner.should eq 0

    # 先頭でさらに上へ送っても動かず、描き直しもしない。
    frames = overlay.frames
    overlay.scrolled = 1.0
    usecase.tick(now + 2300.milliseconds)
    usecase.inner.should eq 0
    overlay.frames.should eq frames

    overlay.scrolled = -1000.0
    usecase.tick(now + 2400.milliseconds)
    usecase.inner.should eq last
  end

  it "欄の出ていない画面では、スティックで送っても何もしない" do
    overlay = PointerOverlay.new
    usecase = Dashboard::Usecase.new(overlay, settings_view, "KxNotifyUtils",
      -> { Dashboard::SettingsSpecCanvas.new.as(Dashboard::Canvas?) }, -> { settings_snapshot(tabs: document_tabs) })
    now = Time.instant
    usecase.tick(now)
    frames = overlay.frames

    overlay.scrolled = -3.0
    usecase.tick(now + 100.milliseconds)
    usecase.inner.should eq 0
    overlay.frames.should eq frames
  end

  it "欄の終わりを越えて頼まれた位置は、出した位置へ合わせる" do
    view = settings_view
    usecase = Dashboard::Usecase.new(PointerOverlay.new, view, "KxNotifyUtils",
      -> { Dashboard::SettingsSpecCanvas.new.as(Dashboard::Canvas?) }, -> { settings_snapshot(tabs: document_tabs) })
    now = Time.instant
    usecase.tick(now)
    usecase.act(Dashboard::View::ACTION_OPEN_SETTINGS)
    usecase.act("inner:9999")
    usecase.tick(now + 2.seconds)
    usecase.inner.should eq view.document.not_nil!.last
  end
end

# 欄を掴んで送る spec の準備。設定のページを開き、欄を描いたところまで進める。
private def grab_setup(tabs = document_tabs)
  overlay = PointerOverlay.new
  snapshot = settings_snapshot(tabs: tabs)
  view = settings_view
  usecase = Dashboard::Usecase.new(overlay, view, "KxNotifyUtils",
    -> { Dashboard::SettingsSpecCanvas.new.as(Dashboard::Canvas?) }, -> { snapshot })
  now = Time.instant
  usecase.tick(now)
  usecase.act(Dashboard::View::ACTION_OPEN_SETTINGS)
  usecase.tick(now + 2.seconds)
  {overlay, view, usecase, now + 2.seconds}
end

private def motion(kind : Dashboard::PointerKind, x : Float64 = 0.0, y : Float64 = 0.0) : Dashboard::PointerEvent
  Dashboard::PointerEvent.new(kind, x, y)
end

describe "中で送れる欄を、トリガーで掴んで送る" do
  before_each { Runtime::I18n.locale = "ja" }

  it "欄の文の範囲は、右端の送るボタンを含まない" do
    view = settings_view
    _, hits = document_render(view, document_tabs)
    area = view.document_area.not_nil!
    button = hits.find!(&.action.starts_with?("inner:"))

    area.contains?(area.x + 10.0, area.y + 10.0).should be_true
    area.contains?(button.x + button.w / 2, button.y + button.h / 2).should be_false
    area.line_h.should be > 0.0
  end

  it "欄を描かなかった画面では、掴める範囲も無い" do
    view = settings_view
    document_render(view, document_tabs)
    view.render(Dashboard::SettingsSpecCanvas.new, settings_snapshot, Dashboard::Page::Status)
    view.document_area.should be_nil
  end

  it "掴んで上へ動かした行数だけ先へ送り、下へ戻すと元へ戻る" do
    overlay, view, usecase, now = grab_setup
    area = view.document_area.not_nil!
    x = area.x + 20.0
    y = area.y + area.h - 10.0
    frames = overlay.frames

    overlay.motions << motion(:press, x, y)
    usecase.tick(now + 100.milliseconds)
    # 掴んだだけでは動かず、描き直しもしない。
    usecase.inner.should eq 0
    overlay.frames.should eq frames

    overlay.motions << motion(:move, x, y - area.line_h * 4)
    usecase.tick(now + 200.milliseconds)
    usecase.inner.should eq 4
    overlay.frames.should eq frames + 1

    # 送る量は掴んだ位置から数える。同じ拍に何度動いても、最後の位置で決まる。
    overlay.motions << motion(:move, x, y - area.line_h * 6)
    overlay.motions << motion(:move, x, y - area.line_h * 1)
    usecase.tick(now + 300.milliseconds)
    usecase.inner.should eq 1

    overlay.motions << motion(:move, x, y)
    overlay.motions << motion(:release, x, y)
    usecase.tick(now + 400.milliseconds)
    usecase.inner.should eq 0
  end

  it "1 行に満たない動きを重ねても、合わせて 1 行を越えれば送る" do
    overlay, view, usecase, now = grab_setup
    area = view.document_area.not_nil!
    x = area.x + 20.0
    y = area.y + area.h - 10.0

    overlay.motions << motion(:press, x, y)
    4.times do |step|
      overlay.motions << motion(:move, x, y - area.line_h * 0.3 * (step + 1))
      usecase.tick(now + (100 * (step + 1)).milliseconds)
    end
    usecase.inner.should eq 1
  end

  it "欄の端で止まり、掴んだまま欄の外へ動かしても送り続ける" do
    overlay, view, usecase, now = grab_setup
    area = view.document_area.not_nil!
    last = view.document.not_nil!.last
    x = area.x + 20.0

    overlay.motions << motion(:press, x, area.y + 10.0)
    overlay.motions << motion(:move, x, area.y + 300.0)
    usecase.tick(now + 100.milliseconds)
    usecase.inner.should eq 0

    overlay.motions << motion(:move, x + 5000.0, -100_000.0)
    usecase.tick(now + 200.milliseconds)
    usecase.inner.should eq last
  end

  it "トリガーを引かずに動かしても送らない" do
    overlay, view, usecase, now = grab_setup
    area = view.document_area.not_nil!

    overlay.motions << motion(:move, area.x + 20.0, area.y + area.h - 10.0)
    overlay.motions << motion(:move, area.x + 20.0, area.y + 10.0)
    usecase.tick(now + 100.milliseconds)
    usecase.inner.should eq 0
  end

  it "欄の外で引いたトリガーでは掴まず、離した位置のボタンを押す" do
    overlay, view, usecase, now = grab_setup
    area = view.document_area.not_nil!
    _, hits = document_render(settings_view, document_tabs)
    down = center(hits.find!(&.action.starts_with?("inner:")))

    overlay.motions << motion(:press, down.x, down.y)
    overlay.motions << motion(:move, area.x + 20.0, area.y + 10.0)
    overlay.motions << motion(:move, down.x, down.y)
    overlay.motions << motion(:release, down.x, down.y)
    usecase.tick(now + 100.milliseconds)
    usecase.inner.should be > 0
    usecase.page.should eq Dashboard::Page::Settings
  end

  it "掴んで離した位置にボタンがあっても押さない" do
    overlay, view, usecase, now = grab_setup
    area = view.document_area.not_nil!
    close = center(document_render(settings_view, document_tabs)[1].find!(&.action.==("tab:second")))

    overlay.motions << motion(:press, area.x + 20.0, area.y + 10.0)
    overlay.motions << motion(:release, close.x, close.y)
    usecase.tick(now + 100.milliseconds)
    usecase.tab.should be_nil

    # 手放したあとは、いつもどおり押せる。
    overlay.motions << motion(:release, close.x, close.y)
    usecase.tick(now + 200.milliseconds)
    usecase.tab.should eq "second"
  end

  it "レーザーがタブの外へ出たら手放す" do
    overlay, view, usecase, now = grab_setup
    area = view.document_area.not_nil!
    x = area.x + 20.0
    y = area.y + area.h - 10.0

    overlay.motions << motion(:press, x, y)
    overlay.motions << motion(:move, x, y - area.line_h * 2)
    overlay.motions << motion(:leave)
    overlay.motions << motion(:move, x, y - area.line_h * 8)
    usecase.tick(now + 100.milliseconds)
    usecase.inner.should eq 2
  end

  it "送るものが無い欄を掴んでも、何も起きない" do
    overlay, view, usecase, now = grab_setup(document_tabs(lines: 2))
    area = view.document_area.not_nil!
    frames = overlay.frames

    overlay.motions << motion(:press, area.x + 20.0, area.y + 30.0)
    overlay.motions << motion(:move, area.x + 20.0, area.y - 500.0)
    overlay.motions << motion(:release, area.x + 20.0, area.y - 500.0)
    usecase.tick(now + 100.milliseconds)
    usecase.inner.should eq 0
    overlay.frames.should eq frames
  end
end

describe "文を掴んで離したあとの惰性" do
  before_each { Runtime::I18n.locale = "ja" }

  it "動かしながら離すと、離したあとも同じ向きへ進み、だんだん遅くなって止まる" do
    overlay, view, usecase, now = grab_setup
    area = view.document_area.not_nil!
    x = area.x + 20.0
    y = area.y + area.h - 10.0

    # 100 ミリ秒で 4 行ぶん上へ動かして離す。1 秒に 40 行の速さである。
    overlay.motions << motion(:press, x, y)
    usecase.tick(now + 100.milliseconds)
    overlay.motions << motion(:move, x, y - area.line_h * 2)
    usecase.tick(now + 150.milliseconds)
    overlay.motions << motion(:move, x, y - area.line_h * 4)
    overlay.motions << motion(:release, x, y - area.line_h * 4)
    usecase.tick(now + 200.milliseconds)
    usecase.inner.should eq 4

    positions = [] of Int32
    (1..300).each do |step|
      usecase.tick(now + 200.milliseconds + (step * 10).milliseconds)
      positions << usecase.inner
    end
    # 戻らずに進む。
    positions.each_cons_pair { |before, after| after.should be >= before }
    # 進む行数は、離したときの速さ（40 行/秒）に GLIDE_TAU を掛けた 14 行に近い。止める速さのぶんだけ手前で止まる。
    (positions.last - 4).should be_close(14, 2)
    # 前半のほうが、後半より多く進む。
    (positions[29] - 4).should be > positions.last - positions[29]
    # 止まったあとは描き直さない。
    frames = overlay.frames
    usecase.tick(now + 10.seconds)
    overlay.frames.should eq frames
  end

  it "下へ動かしながら離すと、前の行へ戻る向きに進む" do
    overlay, view, usecase, now = grab_setup
    usecase.act("inner:20")
    usecase.tick(now + 50.milliseconds)
    area = view.document_area.not_nil!
    x = area.x + 20.0
    y = area.y + 10.0

    overlay.motions << motion(:press, x, y)
    usecase.tick(now + 100.milliseconds)
    overlay.motions << motion(:move, x, y + area.line_h * 4)
    overlay.motions << motion(:release, x, y + area.line_h * 4)
    usecase.tick(now + 200.milliseconds)
    usecase.inner.should eq 16

    usecase.tick(now + 3.seconds)
    usecase.inner.should be < 16
    usecase.inner.should be >= 0
  end

  it "止めてから離すと、惰性は付かない" do
    overlay, view, usecase, now = grab_setup
    area = view.document_area.not_nil!
    x = area.x + 20.0
    y = area.y + area.h - 10.0

    overlay.motions << motion(:press, x, y)
    usecase.tick(now + 100.milliseconds)
    overlay.motions << motion(:move, x, y - area.line_h * 4)
    usecase.tick(now + 150.milliseconds)
    overlay.motions << motion(:release, x, y - area.line_h * 4)
    usecase.tick(now + 600.milliseconds)
    usecase.inner.should eq 4

    usecase.tick(now + 3.seconds)
    usecase.inner.should eq 4
  end

  it "ゆっくり動かして離したときは、惰性は付かない" do
    overlay, view, usecase, now = grab_setup
    area = view.document_area.not_nil!
    x = area.x + 20.0
    y = area.y + area.h - 10.0

    # 1 秒に 2 行の速さ。
    overlay.motions << motion(:press, x, y)
    usecase.tick(now + 100.milliseconds)
    10.times do |step|
      overlay.motions << motion(:move, x, y - area.line_h * 0.2 * (step + 1))
      usecase.tick(now + (200 + step * 100).milliseconds)
    end
    overlay.motions << motion(:release, x, y - area.line_h * 2)
    usecase.tick(now + 1150.milliseconds)
    usecase.inner.should eq 2

    usecase.tick(now + 5.seconds)
    usecase.inner.should eq 2
  end

  it "惰性で動いている欄は、欄の端で止まる" do
    overlay, view, usecase, now = grab_setup(document_tabs(lines: 30))
    area = view.document_area.not_nil!
    last = view.document.not_nil!.last
    x = area.x + 20.0
    y = area.y + area.h - 10.0

    overlay.motions << motion(:press, x, y)
    usecase.tick(now + 100.milliseconds)
    overlay.motions << motion(:move, x, y - area.line_h * 8)
    overlay.motions << motion(:release, x, y - area.line_h * 8)
    usecase.tick(now + 150.milliseconds)

    usecase.tick(now + 5.seconds)
    usecase.inner.should eq last
    frames = overlay.frames
    usecase.tick(now + 6.seconds)
    overlay.frames.should eq frames
  end

  it "惰性で動いている欄は、トリガーを引くと止まる" do
    overlay, view, usecase, now = grab_setup
    area = view.document_area.not_nil!
    x = area.x + 20.0
    y = area.y + area.h - 10.0

    overlay.motions << motion(:press, x, y)
    usecase.tick(now + 100.milliseconds)
    overlay.motions << motion(:move, x, y - area.line_h * 4)
    overlay.motions << motion(:release, x, y - area.line_h * 4)
    usecase.tick(now + 200.milliseconds)
    usecase.tick(now + 300.milliseconds)
    moving = usecase.inner
    moving.should be > 4

    overlay.motions << motion(:press, x, y)
    usecase.tick(now + 310.milliseconds)
    stopped = usecase.inner
    overlay.motions << motion(:release, x, y)
    usecase.tick(now + 320.milliseconds)
    usecase.tick(now + 3.seconds)
    usecase.inner.should eq stopped
  end

  it "惰性で動いている欄は、スティックで送るか、タブを替えると止まる" do
    overlay, view, usecase, now = grab_setup
    area = view.document_area.not_nil!
    x = area.x + 20.0
    y = area.y + area.h - 10.0
    flick = ->(at : Time::Instant) do
      overlay.motions << motion(:press, x, y)
      usecase.tick(at)
      overlay.motions << motion(:move, x, y - area.line_h * 4)
      overlay.motions << motion(:release, x, y - area.line_h * 4)
      usecase.tick(at + 100.milliseconds)
    end

    flick.call(now + 100.milliseconds)
    overlay.scrolled = 1.0
    usecase.tick(now + 210.milliseconds)
    after_stick = usecase.inner
    usecase.tick(now + 3.seconds)
    usecase.inner.should eq after_stick

    flick.call(now + 4.seconds)
    usecase.act("tab:second")
    usecase.tick(now + 4200.milliseconds)
    usecase.act("tab:first")
    usecase.tick(now + 4300.milliseconds)
    usecase.tick(now + 8.seconds)
    usecase.inner.should eq 0
  end

  it "タブの外へ出て手放したときは、惰性は付かない" do
    overlay, view, usecase, now = grab_setup
    area = view.document_area.not_nil!
    x = area.x + 20.0
    y = area.y + area.h - 10.0

    overlay.motions << motion(:press, x, y)
    usecase.tick(now + 100.milliseconds)
    overlay.motions << motion(:move, x, y - area.line_h * 4)
    overlay.motions << motion(:leave)
    usecase.tick(now + 200.milliseconds)
    usecase.tick(now + 3.seconds)
    usecase.inner.should eq 4
  end
end

describe "中で送れる欄のつまみを、トリガーで掴んで動かす" do
  before_each { Runtime::I18n.locale = "ja" }

  it "溝は送るボタンと同じ列の幅を持ち、ボタンとも文の範囲とも重ならない" do
    view = settings_view
    _, hits = document_render(view, document_tabs)
    track = view.document_track.not_nil!
    area = view.document_area.not_nil!
    buttons = hits.select(&.action.starts_with?("inner:"))

    track.w.should eq Dashboard::View::DOCUMENT_BAR_W
    track.thumb_y.should eq track.y
    track.thumb?(track.y + 1.0).should be_true
    track.thumb?(track.y + track.h - 1.0).should be_false
    buttons.each { |button| track.contains?(button.x + button.w / 2, button.y + button.h / 2).should be_false }
    area.contains?(track.x + 1.0, track.y + 1.0).should be_false
  end

  it "文が欄に収まるときと、欄を描かなかったときは、溝も無い" do
    view = settings_view
    document_render(view, document_tabs(lines: 2))
    view.document_track.should be_nil

    document_render(view, document_tabs)
    view.document_track.should_not be_nil
    view.render(Dashboard::SettingsSpecCanvas.new, settings_snapshot, Dashboard::Page::Status)
    view.document_track.should be_nil
  end

  it "つまみを掴んで下へ動かすと先へ送り、溝の端まで動かすと欄の端になる" do
    overlay, view, usecase, now = grab_setup
    track = view.document_track.not_nil!
    last = view.document.not_nil!.last
    x = track.x + track.w / 2
    y = track.y + track.thumb_h / 2
    range = track.h - track.thumb_h

    overlay.motions << motion(:press, x, y)
    usecase.tick(now + 100.milliseconds)
    # つまみの上を掴んだだけでは動かない。
    usecase.inner.should eq 0

    overlay.motions << motion(:move, x, y + range / 2)
    usecase.tick(now + 200.milliseconds)
    usecase.inner.should eq (last / 2.0).round.to_i

    overlay.motions << motion(:move, x, y + range + 500.0)
    usecase.tick(now + 300.milliseconds)
    usecase.inner.should eq last

    overlay.motions << motion(:move, x, y - 500.0)
    overlay.motions << motion(:release, x, y - 500.0)
    usecase.tick(now + 400.milliseconds)
    usecase.inner.should eq 0
  end

  it "つまみは、速く動かして離しても、離した位置で止まる" do
    overlay, view, usecase, now = grab_setup
    track = view.document_track.not_nil!
    x = track.x + track.w / 2
    y = track.y + track.thumb_h / 2
    range = track.h - track.thumb_h

    overlay.motions << motion(:press, x, y)
    usecase.tick(now + 100.milliseconds)
    overlay.motions << motion(:move, x, y + range / 4)
    usecase.tick(now + 150.milliseconds)
    overlay.motions << motion(:move, x, y + range / 2)
    overlay.motions << motion(:release, x, y + range / 2)
    usecase.tick(now + 200.milliseconds)
    stopped = usecase.inner
    stopped.should be > 0

    frames = overlay.frames
    usecase.tick(now + 300.milliseconds)
    usecase.tick(now + 3.seconds)
    usecase.inner.should eq stopped
    overlay.frames.should eq frames
  end

  it "溝の、つまみの無いところで引くと、つまみの中央をそこへ合わせて掴む" do
    overlay, view, usecase, now = grab_setup
    track = view.document_track.not_nil!
    last = view.document.not_nil!.last
    x = track.x + 2.0

    overlay.motions << motion(:press, x, track.y + track.h / 2)
    usecase.tick(now + 100.milliseconds)
    usecase.inner.should eq (last / 2.0).round.to_i

    overlay.motions << motion(:move, x, track.y + track.h - 1.0)
    overlay.motions << motion(:release, x, track.y + track.h - 1.0)
    usecase.tick(now + 200.milliseconds)
    usecase.inner.should eq last
  end

  it "つまみを掴んで離した位置にボタンがあっても押さない" do
    overlay, view, usecase, now = grab_setup
    track = view.document_track.not_nil!
    tab = center(document_render(settings_view, document_tabs)[1].find!(&.action.==("tab:second")))

    overlay.motions << motion(:press, track.x + 2.0, track.y + 2.0)
    overlay.motions << motion(:release, tab.x, tab.y)
    usecase.tick(now + 100.milliseconds)
    usecase.tab.should be_nil
  end
end

describe "レーザーの動きの受け取り" do
  it "引いた、動いた、離した、外へ出たを、起きた順に、左上を原点にして返す" do
    FakePointerCalls.events.clear
    FakePointerCalls.events << {301_u32, 100.0_f32, 40.0_f32}
    FakePointerCalls.events << {300_u32, 100.0_f32, 140.0_f32}
    FakePointerCalls.events << {302_u32, 100.0_f32, 240.0_f32}
    FakePointerCalls.events << {304_u32, 0.0_f32, 0.0_f32}
    FakePointerCalls.events << {303_u32, 1.0_f32, 1.0_f32}

    input = Dashboard::OverlayPointer.input(FakePointerCalls.table, 7_u64, 640)
    input.pointer.should eq [
      motion(:press, 100.0, 600.0),
      motion(:move, 100.0, 500.0),
      motion(:release, 100.0, 400.0),
      motion(:leave),
    ]
    input.clicks.should eq [Dashboard::Click.new(100.0, 400.0)]
  end

  it "壊れた位置は読まない" do
    FakePointerCalls.events.clear
    FakePointerCalls.events << {300_u32, 10.0_f32, Float32::NAN}
    FakePointerCalls.events << {302_u32, Float32::INFINITY, 10.0_f32}

    input = Dashboard::OverlayPointer.input(FakePointerCalls.table, 7_u64, 640)
    input.pointer.should be_empty
    input.clicks.should be_empty
  end

  it "動きを渡されなければ、押して離した位置を離した動きとして並べる" do
    input = Dashboard::Input.new([Dashboard::Click.new(1.0, 2.0)])
    input.pointer.should eq [motion(:release, 1.0, 2.0)]
  end
end

describe "スティックで送る操作の受け取り" do
  it "レーザーで押せるようにするときに、送るイベントも頼む" do
    FakePointerCalls.flags.clear
    Dashboard::OverlayPointer.enable(FakePointerCalls.table, 7_u64, 1024, 640).should eq 0
    FakePointerCalls.flags.should eq [{1 << 6, true}]
  end

  it "送るイベントの縦の量を足し合わせ、ほかの入力と一緒に返す" do
    FakePointerCalls.events.clear
    FakePointerCalls.events << {305_u32, 9.0_f32, -1.0_f32}
    FakePointerCalls.events << {302_u32, 10.0_f32, 20.0_f32}
    FakePointerCalls.events << {305_u32, 0.0_f32, -0.5_f32}
    FakePointerCalls.events << {305_u32, 0.0_f32, Float32::NAN}

    input = Dashboard::OverlayPointer.input(FakePointerCalls.table, 7_u64, 640)
    input.scroll.should eq -1.5
    input.clicks.should eq [Dashboard::Click.new(10.0, 620.0)]
  end
end
