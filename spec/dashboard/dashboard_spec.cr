require "../spec_helper"
require "../../src/dashboard/frame_presenter"
require "../../src/dashboard/pc_presenter"
require "../../src/dashboard/shared_openvr_overlay"
require "../../src/dashboard/usecase"
require "../../src/runtime/i18n"

# 描いた文字を記録するだけの Canvas。抽象メソッドの既定値の書き方を合わせるため、同じモジュールの中に置く。幅は 1 文字を字の大きさの半分として数える。
module Dashboard
  class RecordingCanvas < Canvas
    getter texts = [] of String
    getter width : Int32
    getter height : Int32

    def initialize(@width = View::WIDTH, @height = View::HEIGHT)
    end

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

private class FakeOverlay < Dashboard::OverlayRepository
  property? running : Bool = true
  property? quit : Bool = false
  property? accept_raw : Bool = true
  getter? opened : Bool = false
  getter created = [] of String
  getter destroyed = [] of UInt64
  getter frames = 0
  getter thumbnails = [] of {Int32, Int32}

  def open : Bool
    @opened = running?
  end

  def close : Nil
    @opened = false
  end

  def create_dashboard(key : String, name : String, width_m : Float32) : UInt64?
    @created << key
    7_u64
  end

  def destroy(handle : UInt64) : Nil
    @destroyed << handle
  end

  def set_raw(handle : UInt64, pixels : Bytes, width : Int32, height : Int32) : Bool
    @frames += 1 if accept_raw?
    accept_raw?
  end

  def set_thumbnail(pixels : Bytes, width : Int32, height : Int32) : Bool
    @thumbnails << {width, height}
    true
  end

  def enable_pointer(handle : UInt64, width : Int32, height : Int32) : Bool
    true
  end

  # 「閉じる」を出すように頼まれたタブと、次に読まれたときに「閉じる」が押されたと返すか。
  getter closable = [] of UInt64
  property? close_pressed : Bool = false

  def enable_close(handle : UInt64) : Bool
    @closable << handle
    true
  end

  def input(handle : UInt64, height : Int32) : Dashboard::Input
    pressed = close_pressed?
    @close_pressed = false
    Dashboard::Input.new([] of Dashboard::Click, closed: pressed)
  end

  def show_keyboard(handle : UInt64, description : String, text : String, multiline : Bool) : Bool
    false
  end

  def visible?(handle : UInt64) : Bool
    true
  end

  def quit_requested? : Bool
    quit?
  end
end

private def dashboard_translate
  ->(key : String, vars : Hash(String, String)) { Runtime::I18n.t(key, vars) }
end

private def frame_state(
  xsoverlay = true, relay = true, clients = 0, battery : Dashboard::BatteryStatus? = nil,
  suppressing = false, recent = [] of Dashboard::RecentEntry,
  notifying = Dashboard::FrameState::Notifying::Running, listening = true,
)
  Dashboard::FrameState.new(
    version: "1.2.3", xsoverlay_connected: xsoverlay, notifying: notifying, relay_enabled: relay,
    relay_listening: listening, relay_port: 24207, pc_clients: clients, battery: battery, suppressing: suppressing, recent: recent)
end

private def pc_state(
  sink = Dashboard::PcState::Sink::PcConnected, relay = Dashboard::PcState::Relay::Running,
  health : Dashboard::PcState::Health? = nil, recent = [] of Dashboard::PcRecent,
)
  Dashboard::PcState.new(version: "1.2.3", sink: sink, relay: relay, health: health, recent: recent)
end

private def dashboard_snapshot(clients = 0)
  Dashboard::FramePresenter.new(dashboard_translate).snapshot(frame_state(clients: clients))
end

private def dashboard_view
  Dashboard::View.new(dashboard_translate)
end

private def rendered_snapshot(snapshot : Dashboard::Snapshot) : Array(String)
  canvas = Dashboard::RecordingCanvas.new
  dashboard_view.render(canvas, snapshot)
  canvas.texts
end

# Frame 版の状態を画面まで通して、描いた文字を返す。
private def rendered(state : Dashboard::FrameState) : Array(String)
  rendered_snapshot(Dashboard::FramePresenter.new(dashboard_translate).snapshot(state))
end

# PC 版の状態を画面まで通して、描いた文字を返す。
private def rendered_pc(state : Dashboard::PcState) : Array(String)
  rendered_snapshot(Dashboard::PcPresenter.new(dashboard_translate).snapshot(state))
end

describe Dashboard::Recent do
  it "新しいものを先頭に、決めた件数まで持つ" do
    recent = Dashboard::Recent.new
    (Dashboard::Recent::CAPACITY + 2).times { |index| recent.add("通知 #{index}", Dashboard::RecentEntry::Origin::Pc) }

    recent.entries.size.should eq Dashboard::Recent::CAPACITY
    recent.entries.first.title.should eq "通知 #{Dashboard::Recent::CAPACITY + 1}"
    recent.revision.should eq Dashboard::Recent::CAPACITY + 2
  end
end

describe Dashboard::FramePresenter do
  it "接続の状態と版を出す" do
    texts = rendered(frame_state(clients: 1))
    texts.should contain("バージョン 1.2.3")
    texts.should contain("接続しています")
    texts.should contain("1 台が接続しています")
    texts.should contain("読み取れません")
  end

  it "XSOverlay に接続できていないことと、PC 版を待っていることを出す" do
    texts = rendered(frame_state(xsoverlay: false))
    texts.should contain("接続できません")
    texts.should contain("接続待ち（ポート 24207）")
  end

  it "中継のポートで待ち受けられていないことを出す" do
    texts = rendered(frame_state(listening: false))
    texts.should contain("ポート 24207 で待ち受けられません")
    texts.should_not contain("接続待ち")
  end

  it "中継が無効ならそう出す" do
    rendered(frame_state(relay: false)).should contain("無効にしています")
  end

  it "バッテリーの残量と充電中かを出す" do
    rendered(frame_state(battery: Dashboard::BatteryStatus.new(64, false))).should contain("64%")
    rendered(frame_state(battery: Dashboard::BatteryStatus.new(64, true))).should contain("64%（充電中）")
  end

  it "バッテリーの残量で良し悪しを分ける" do
    presenter = Dashboard::FramePresenter.new(dashboard_translate)
    tone = ->(percent : Int32, charging : Bool) do
      presenter.snapshot(frame_state(battery: Dashboard::BatteryStatus.new(percent, charging))).cards[3].tone
    end
    tone.call(64, false).should eq Dashboard::Tone::Ok
    tone.call(15, false).should eq Dashboard::Tone::Warn
    tone.call(8, false).should eq Dashboard::Tone::Ng
    tone.call(8, true).should eq Dashboard::Tone::Ok
  end

  it "直近の通知を、出どころと時刻を付けて出す" do
    at = Time.local(2026, 12, 6, 21, 34, 0)
    texts = rendered(frame_state(recent: [
      Dashboard::RecentEntry.new(at, "Discord: 新着", Dashboard::RecentEntry::Origin::Pc),
      Dashboard::RecentEntry.new(at, "バッテリー", Dashboard::RecentEntry::Origin::Frame),
    ]))
    texts.should contain("21:34")
    texts.should contain("Discord: 新着")
    texts.should contain("PC")
    texts.should contain("Frame")
    texts.should_not contain("通知はまだありません。")
  end

  it "Frame の中で出た通知は、アプリの名前と、届いたかどうかを出す" do
    at = Time.local(2026, 12, 6, 21, 34, 0)
    presenter = Dashboard::FramePresenter.new(dashboard_translate)
    rows = presenter.snapshot(frame_state(recent: [
      Dashboard::RecentEntry.new(at, "新着", Dashboard::RecentEntry::Origin::Frame, "Vesktop", true),
      Dashboard::RecentEntry.new(at, "届かなかった", Dashboard::RecentEntry::Origin::Frame, "Vesktop", false),
    ])).rows
    rows.map(&.label).should eq ["Vesktop", "Vesktop"]
    rows.map(&.label_tone).should eq [Dashboard::Tone::Accent, Dashboard::Tone::Ng]
  end

  it "Frame 版の通知を送っているか、止めているかを出す" do
    presenter = Dashboard::FramePresenter.new(dashboard_translate)
    card = ->(notifying : Dashboard::FrameState::Notifying) { presenter.snapshot(frame_state(notifying: notifying)).cards[1] }
    card.call(Dashboard::FrameState::Notifying::Running).value.should eq "中継しています"
    card.call(Dashboard::FrameState::Notifying::Running).tone.should eq Dashboard::Tone::Ok
    card.call(Dashboard::FrameState::Notifying::Paused).value.should eq "一時停止しています"
    card.call(Dashboard::FrameState::Notifying::Sleeping).value.should eq "睡眠中のため止めています"
  end

  it "通知が無ければそう出す" do
    rendered(frame_state).should contain("通知はまだありません。")
  end

  it "PC 版に任せている間はそう出す" do
    rendered(frame_state(suppressing: true)).should contain("障害検知の通知は PC 版に任せています")
    rendered(frame_state).should_not contain("障害検知の通知は PC 版に任せています")
  end
end

describe Dashboard::PcPresenter do
  it "通知の送り先を出す" do
    rendered_pc(pc_state).should contain("PC の XSOverlay")
    rendered_pc(pc_state(sink: Dashboard::PcState::Sink::PcDisconnected)).should contain("XSOverlay に接続できません")
    rendered_pc(pc_state(sink: Dashboard::PcState::Sink::PcUdp)).should contain("PC の XSOverlay（UDP）")
    rendered_pc(pc_state(sink: Dashboard::PcState::Sink::FrameRelay)).should contain("Steam Frame（Frame 版を経由）")
    rendered_pc(pc_state(sink: Dashboard::PcState::Sink::FrameUdp)).should contain("Steam Frame（UDP）")
    rendered_pc(pc_state(sink: Dashboard::PcState::Sink::Disabled)).should contain("無効にしています")
  end

  it "届くかどうかが分かる送り先にだけ、良し悪しを付ける" do
    presenter = Dashboard::PcPresenter.new(dashboard_translate)
    tone = ->(sink : Dashboard::PcState::Sink) { presenter.snapshot(pc_state(sink: sink)).cards[0].tone }
    tone.call(Dashboard::PcState::Sink::PcConnected).should eq Dashboard::Tone::Ok
    tone.call(Dashboard::PcState::Sink::FrameRelay).should eq Dashboard::Tone::Ok
    tone.call(Dashboard::PcState::Sink::PcDisconnected).should eq Dashboard::Tone::Ng
    tone.call(Dashboard::PcState::Sink::PcUdp).should eq Dashboard::Tone::Muted
    tone.call(Dashboard::PcState::Sink::FrameUdp).should eq Dashboard::Tone::Muted
  end

  it "中継を止めているときは、その理由を出す" do
    rendered_pc(pc_state).should contain("中継しています")
    rendered_pc(pc_state(relay: Dashboard::PcState::Relay::Paused)).should contain("一時停止しています")
    rendered_pc(pc_state(relay: Dashboard::PcState::Relay::Sleeping)).should contain("睡眠中のため止めています")
  end

  it "システムヘルスの計測値を、取れているものだけ出す" do
    rendered_pc(pc_state).should contain("監視していません")
    rendered_pc(pc_state(health: Dashboard::PcState::Health.new(nil, nil))).should contain("値が取れていません")
    rendered_pc(pc_state(health: Dashboard::PcState::Health.new(62, nil))).should contain("メモリ 62%")
    rendered_pc(pc_state(health: Dashboard::PcState::Health.new(62, 71))).should contain("メモリ 62%　GPU 71℃")
  end

  it "直近の通知を、アプリの名前と時刻を付けて出す" do
    at = Time.local(2026, 12, 6, 21, 34, 0)
    texts = rendered_pc(pc_state(recent: [Dashboard::PcRecent.new(at, "Discord", "新しいメッセージ", true)]))
    texts.should contain("21:34")
    texts.should contain("Discord")
    texts.should contain("新しいメッセージ")
  end

  it "通知先が受け取らなかった通知は、色で見分けられるようにする" do
    at = Time.local(2026, 12, 6, 21, 34, 0)
    snapshot = Dashboard::PcPresenter.new(dashboard_translate).snapshot(pc_state(recent: [
      Dashboard::PcRecent.new(at, "Discord", "届いた", true),
      Dashboard::PcRecent.new(at, "Discord", "届かなかった", false),
    ]))
    snapshot.rows.map(&.label_tone).should eq [Dashboard::Tone::Accent, Dashboard::Tone::Ng]
  end
end

describe Dashboard::View do
  it "札を何枚でも並べる" do
    cards = Array.new(4) { |index| Dashboard::Card.new("札 #{index}", "値 #{index}", Dashboard::Tone::Ok) }
    texts = rendered_snapshot(Dashboard::Snapshot.new("1.2.3", cards, "", [] of Dashboard::Row))
    4.times { |index| texts.should contain("値 #{index}") }
  end

  it "枠に収まらない件名は末尾を切る" do
    at = Time.local(2026, 12, 6, 21, 34, 0)
    long = "あ" * 300
    texts = rendered(frame_state(recent: [Dashboard::RecentEntry.new(at, long, Dashboard::RecentEntry::Origin::Pc)]))
    cut = texts.find!(&.starts_with?("あ"))
    cut.should end_with("…")
    cut.size.should be < long.size
  end

  it "とても長い件名でも、測る回数は件名の長さに比例しない" do
    at = Time.local(2026, 12, 6, 21, 34, 0)
    long = "あ" * 200_000
    elapsed = Time.measure do
      texts = rendered(frame_state(recent: [Dashboard::RecentEntry.new(at, long, Dashboard::RecentEntry::Origin::Pc)]))
      texts.find!(&.starts_with?("あ")).should end_with("…")
    end
    elapsed.should be < 2.seconds
  end

  it "長いアプリの名前は、件名の欄を残して切る" do
    at = Time.local(2026, 12, 6, 21, 34, 0)
    texts = rendered_pc(pc_state(recent: [Dashboard::PcRecent.new(at, "A" * 200, "件名", true)]))
    texts.find!(&.starts_with?("A")).should end_with("…")
    texts.should contain("件名")
  end

  it "枠に入り切らない行は描かない" do
    at = Time.local(2026, 12, 6, 21, 34, 0)
    entries = Array.new(20) { |index| Dashboard::PcRecent.new(at, "Discord", "通知 #{index}", true) }
    texts = rendered_pc(pc_state(recent: entries))
    texts.should contain("通知 0")
    texts.should contain("通知 5")
    texts.should_not contain("通知 6")
  end
end

describe Dashboard::Usecase do
  it "SteamVR につながったらタブを作って描く" do
    overlay = FakeOverlay.new
    usecase = Dashboard::Usecase.new(overlay, dashboard_view, "KxNotifyUtils",
      -> { Dashboard::RecordingCanvas.new.as(Dashboard::Canvas?) }, -> { dashboard_snapshot })

    usecase.tick
    usecase.active?.should be_true
    overlay.created.should eq [Dashboard::Usecase::OVERLAY_KEY]
    overlay.frames.should eq 1
  end

  it "タブを作るたびに、アイコンを 1 回だけ渡す" do
    overlay = FakeOverlay.new
    usecase = Dashboard::Usecase.new(overlay, dashboard_view, "KxNotifyUtils",
      -> { Dashboard::RecordingCanvas.new.as(Dashboard::Canvas?) }, -> { dashboard_snapshot },
      -> { Dashboard::RecordingCanvas.new(Dashboard::Icon::SIZE, Dashboard::Icon::SIZE).as(Dashboard::Canvas?) })
    now = Time.instant
    usecase.tick(now)
    usecase.tick(now + 2.seconds)

    overlay.thumbnails.should eq [{Dashboard::Icon::SIZE, Dashboard::Icon::SIZE}]
  end

  it "版の名前に -test が付くときだけ、アイコンの色を入れ替える" do
    Dashboard::Icon.inverted?("0.2.6-test5").should be_true
    Dashboard::Icon.inverted?("0.2.6").should be_false
    # 手元のビルドの既定値は、安定版と同じ色にする。
    Dashboard::Icon.inverted?("0.1.0-dev").should be_false
  end

  it "アイコンの描画先が無ければ、アイコンを付けずにタブを出す" do
    overlay = FakeOverlay.new
    usecase = Dashboard::Usecase.new(overlay, dashboard_view, "KxNotifyUtils",
      -> { Dashboard::RecordingCanvas.new.as(Dashboard::Canvas?) }, -> { dashboard_snapshot })
    usecase.tick

    usecase.active?.should be_true
    overlay.thumbnails.should be_empty
  end

  it "状態が変わったときだけ描き直す" do
    overlay = FakeOverlay.new
    clients = 0
    usecase = Dashboard::Usecase.new(overlay, dashboard_view, "KxNotifyUtils",
      -> { Dashboard::RecordingCanvas.new.as(Dashboard::Canvas?) }, -> { dashboard_snapshot(clients: clients) })
    now = Time.instant
    usecase.tick(now)

    usecase.tick(now + 2.seconds)
    overlay.frames.should eq 1

    clients = 1
    usecase.tick(now + 4.seconds)
    overlay.frames.should eq 2
  end

  it "渡せなかった画面は、次の機会に描き直す" do
    overlay = FakeOverlay.new
    overlay.accept_raw = false
    usecase = Dashboard::Usecase.new(overlay, dashboard_view, "KxNotifyUtils",
      -> { Dashboard::RecordingCanvas.new.as(Dashboard::Canvas?) }, -> { dashboard_snapshot })
    now = Time.instant
    usecase.tick(now)
    overlay.frames.should eq 0

    overlay.accept_raw = true
    usecase.tick(now + 2.seconds)
    overlay.frames.should eq 1
  end

  it "SteamVR が動いていなければ、間隔を空けてつなぎ直す" do
    overlay = FakeOverlay.new
    overlay.running = false
    usecase = Dashboard::Usecase.new(overlay, dashboard_view, "KxNotifyUtils",
      -> { Dashboard::RecordingCanvas.new.as(Dashboard::Canvas?) }, -> { dashboard_snapshot })
    now = Time.instant
    usecase.tick(now)
    usecase.active?.should be_false

    overlay.running = true
    usecase.tick(now + 1.second)
    usecase.active?.should be_false

    usecase.tick(now + Dashboard::Usecase::RETRY_INTERVAL + 1.second)
    usecase.active?.should be_true
  end

  it "SteamVR が終了するときはタブを消して手放す" do
    overlay = FakeOverlay.new
    usecase = Dashboard::Usecase.new(overlay, dashboard_view, "KxNotifyUtils",
      -> { Dashboard::RecordingCanvas.new.as(Dashboard::Canvas?) }, -> { dashboard_snapshot })
    now = Time.instant
    usecase.tick(now)

    overlay.quit = true
    usecase.tick(now + 2.seconds)
    usecase.active?.should be_false
    overlay.destroyed.should eq [7_u64]
    overlay.opened?.should be_false
  end

  it "「閉じる」を受け取る先があるときだけ、アイコンに「閉じる」を出す" do
    plain = FakeOverlay.new
    Dashboard::Usecase.new(plain, dashboard_view, "KxNotifyUtils",
      -> { Dashboard::RecordingCanvas.new.as(Dashboard::Canvas?) }, -> { dashboard_snapshot }).tick
    plain.closable.should be_empty

    overlay = FakeOverlay.new
    usecase = Dashboard::Usecase.new(overlay, dashboard_view, "KxNotifyUtils",
      -> { Dashboard::RecordingCanvas.new.as(Dashboard::Canvas?) }, -> { dashboard_snapshot })
    usecase.on_closed = -> { }
    usecase.tick
    overlay.closable.should eq [7_u64]
  end

  it "アイコンの「閉じる」が押されたら、タブを消して手放してから知らせる" do
    overlay = FakeOverlay.new
    usecase = Dashboard::Usecase.new(overlay, dashboard_view, "KxNotifyUtils",
      -> { Dashboard::RecordingCanvas.new.as(Dashboard::Canvas?) }, -> { dashboard_snapshot })
    opened_at_close = [] of Bool
    usecase.on_closed = -> { opened_at_close << overlay.opened?; nil }
    now = Time.instant
    usecase.tick(now)

    overlay.close_pressed = true
    usecase.tick(now + 2.seconds)
    usecase.active?.should be_false
    overlay.destroyed.should eq [7_u64]
    opened_at_close.should eq [false]
  end

  it "休んでいる間は SteamVR へつながず、休みが明けたら間隔を待たずにタブを作り直す" do
    overlay = FakeOverlay.new
    usecase = Dashboard::Usecase.new(overlay, dashboard_view, "KxNotifyUtils",
      -> { Dashboard::RecordingCanvas.new.as(Dashboard::Canvas?) }, -> { dashboard_snapshot })
    resting = false
    usecase.on_closed = -> { resting = true; nil }
    usecase.suspended = -> { resting }
    now = Time.instant
    usecase.tick(now)

    overlay.close_pressed = true
    usecase.tick(now + 2.seconds)
    usecase.tick(now + Dashboard::Usecase::RETRY_INTERVAL + 3.seconds)
    usecase.active?.should be_false
    overlay.opened?.should be_false
    overlay.created.size.should eq 1

    resting = false
    usecase.tick(now + Dashboard::Usecase::RETRY_INTERVAL + 4.seconds)
    usecase.active?.should be_true
    overlay.created.size.should eq 2
  end

  it "「閉じる」を受け取る先が無ければ、届いても何もしない" do
    overlay = FakeOverlay.new
    usecase = Dashboard::Usecase.new(overlay, dashboard_view, "KxNotifyUtils",
      -> { Dashboard::RecordingCanvas.new.as(Dashboard::Canvas?) }, -> { dashboard_snapshot })
    now = Time.instant
    usecase.tick(now)

    overlay.close_pressed = true
    usecase.tick(now + 2.seconds)
    usecase.active?.should be_true
  end

  it "接続が知らないうちに閉じていたら、つながり直したときにタブを作り直す" do
    overlay = FakeOverlay.new
    usecase = Dashboard::Usecase.new(overlay, dashboard_view, "KxNotifyUtils",
      -> { Dashboard::RecordingCanvas.new.as(Dashboard::Canvas?) }, -> { dashboard_snapshot })
    now = Time.instant
    usecase.tick(now)

    overlay.running = false
    overlay.close
    usecase.tick(now + 2.seconds)
    usecase.active?.should be_false

    overlay.running = true
    usecase.tick(now + Dashboard::Usecase::RETRY_INTERVAL + 1.second)
    usecase.active?.should be_true
    overlay.created.size.should eq 2
    overlay.frames.should eq 2
  end

  it "描画先を作れなければ、タブを消して以後は何もしない" do
    overlay = FakeOverlay.new
    usecase = Dashboard::Usecase.new(overlay, dashboard_view, "KxNotifyUtils",
      -> { nil.as(Dashboard::Canvas?) }, -> { dashboard_snapshot })
    now = Time.instant
    usecase.tick(now)
    usecase.active?.should be_false

    usecase.tick(now + Dashboard::Usecase::RETRY_INTERVAL + 1.second)
    overlay.created.size.should eq 1
  end
end

# SteamVR の代わりに呼ばれる関数。C の関数ポインタとして渡すので、数は外の変数で数える。
module FakeOverlayCalls
  class_property raw = 0
  class_property texture = 0
  class_property texture_error = 0
  class_property last_texture = Pointer(Void).null

  def self.reset : Nil
    @@raw = 0
    @@texture = 0
    @@texture_error = 0
    @@last_texture = Pointer(Void).null
  end

  # SetOverlayRaw と SetOverlayTexture だけを差し替えた FnTable。
  def self.table : Void*
    table = Pointer(Dashboard::LibOpenVROverlay::IVROverlayFnTable).malloc(1)
    table.value.set_overlay_raw = ->(_handle : UInt64, _pixels : Void*, _width : UInt32, _height : UInt32, _depth : UInt32) do
      FakeOverlayCalls.raw += 1
      0
    end.pointer
    table.value.set_overlay_texture = ->(_handle : UInt64, texture : Dashboard::LibOpenVROverlay::Texture*) do
      FakeOverlayCalls.texture += 1
      FakeOverlayCalls.last_texture = texture.value.handle
      FakeOverlayCalls.texture_error
    end.pointer
    table.as(Void*)
  end
end

private class FakeUploader < Dashboard::TextureUploader
  property? available : Bool = true
  getter uploads = 0

  def upload(pixels : Bytes, width : Int32, height : Int32) : Void*?
    @uploads += 1
    available? ? Pointer(Void).new(0x1234_u64) : nil
  end
end

private def texture_overlay(uploader : Dashboard::TextureUploader?)
  FakeOverlayCalls.reset
  table = FakeOverlayCalls.table
  overlay = Dashboard::SharedOpenVROverlay.new(-> { true }, -> { 1_i64 }, ->(_version : String) { table }, uploader)
  overlay.open
  overlay
end

describe Dashboard::SharedOpenVROverlay do
  describe "#set_raw" do
    it "テクスチャを使えるなら、画素をテクスチャへ載せて渡す" do
      uploader = FakeUploader.new
      overlay = texture_overlay(uploader)

      overlay.set_raw(7_u64, Bytes.new(16), 2, 2).should be_true
      overlay.set_raw(7_u64, Bytes.new(16), 2, 2).should be_true
      uploader.uploads.should eq 2
      FakeOverlayCalls.texture.should eq 2
      FakeOverlayCalls.last_texture.address.should eq 0x1234
      FakeOverlayCalls.raw.should eq 0
    end

    it "テクスチャを用意できなければ、以後は画素をそのまま渡す" do
      uploader = FakeUploader.new
      uploader.available = false
      overlay = texture_overlay(uploader)

      overlay.set_raw(7_u64, Bytes.new(16), 2, 2).should be_true
      overlay.set_raw(7_u64, Bytes.new(16), 2, 2).should be_true
      uploader.uploads.should eq 1
      FakeOverlayCalls.texture.should eq 0
      FakeOverlayCalls.raw.should eq 2
    end

    it "SteamVR がテクスチャを受け取らなければ、以後は画素をそのまま渡す" do
      uploader = FakeUploader.new
      overlay = texture_overlay(uploader)
      FakeOverlayCalls.texture_error = 1

      overlay.set_raw(7_u64, Bytes.new(16), 2, 2).should be_true
      overlay.set_raw(7_u64, Bytes.new(16), 2, 2).should be_true
      FakeOverlayCalls.texture.should eq 1
      FakeOverlayCalls.raw.should eq 2
    end

    it "テクスチャの手段を渡されなければ、画素をそのまま渡す" do
      overlay = texture_overlay(nil)
      overlay.set_raw(7_u64, Bytes.new(16), 2, 2).should be_true
      FakeOverlayCalls.raw.should eq 1
    end

    it "大きさの合わない画素は渡さない" do
      overlay = texture_overlay(FakeUploader.new)
      overlay.set_raw(7_u64, Bytes.new(15), 2, 2).should be_false
      FakeOverlayCalls.texture.should eq 0
      FakeOverlayCalls.raw.should eq 0
    end
  end

  it "タブを作る前は、アイコンを渡さない" do
    overlay = texture_overlay(nil)
    overlay.set_thumbnail(Bytes.new(16), 2, 2).should be_false
    FakeOverlayCalls.raw.should eq 0
  end

  # 関数は呼ばないので、中身が空の FnTable で足りる。
  table = Pointer(Dashboard::LibOpenVROverlay::IVROverlayFnTable).malloc(1).as(Void*)

  it "持ち主が初期化できていなければ開けない" do
    asked = [] of String
    overlay = Dashboard::SharedOpenVROverlay.new(-> { false }, -> { 0_i64 }, ->(version : String) { asked << version; table })
    overlay.open.should be_false
    overlay.opened?.should be_false
    asked.should be_empty
  end

  it "持ち主の接続から IVROverlay を受け取って開く" do
    asked = [] of String
    overlay = Dashboard::SharedOpenVROverlay.new(-> { true }, -> { 1_i64 }, ->(version : String) { asked << version; table })
    overlay.open.should be_true
    overlay.opened?.should be_true
    asked.should eq [Dashboard::SharedOpenVROverlay::IVROVERLAY_VERSION]
  end

  it "持ち主が初期化し直したら、受け取り直すまで閉じている扱いにする" do
    session = 1_i64
    overlay = Dashboard::SharedOpenVROverlay.new(-> { true }, -> { session }, ->(_version : String) { table })
    overlay.open.should be_true

    session = 2_i64
    overlay.opened?.should be_false
    overlay.open.should be_true
    overlay.opened?.should be_true
  end

  it "持ち主が閉じたら、閉じている扱いにする" do
    connected = true
    overlay = Dashboard::SharedOpenVROverlay.new(-> { connected }, -> { 1_i64 }, ->(_version : String) { table })
    overlay.open.should be_true

    connected = false
    overlay.opened?.should be_false
    overlay.set_raw(7_u64, Bytes.new(4), 1, 1).should be_false
  end

  it "SteamVR が版を持たなければ開かず、同じ接続では確かめ直さない" do
    asked = 0
    overlay = Dashboard::SharedOpenVROverlay.new(-> { true }, -> { 1_i64 }, ->(_version : String) { asked += 1; Pointer(Void).null })
    overlay.open.should be_false
    overlay.open.should be_false
    asked.should eq 1
  end

  it "終了のイベントは読まない" do
    overlay = Dashboard::SharedOpenVROverlay.new(-> { true }, -> { 1_i64 }, ->(_version : String) { table })
    overlay.open
    overlay.quit_requested?.should be_false
  end
end

# libopenvr_api.so は Linux でしか読まない。Windows では dlopen が無く、ファイルごと読み込まない。
{% unless flag?(:windows) %}
  require "../../src/dashboard/openvr_overlay"

  describe Dashboard::OpenVROverlay do
    it "指定があればその場所だけを見る" do
      Dashboard::OpenVROverlay.library_candidates("/custom/libopenvr_api.so", {"HOME" => "/nonexistent"}).should eq(
        ["/custom/libopenvr_api.so"])
    end

    it "指定が無ければ Steam Frame の既定の場所を見る" do
      candidates = Dashboard::OpenVROverlay.library_candidates("", {"HOME" => "/nonexistent"})
      candidates.first.should start_with("/opt/steamvr/bin/linux")
      candidates.first.should end_with("/libopenvr_api.so")
    end

    it "SteamVR が入っていなければ開けない" do
      overlay = Dashboard::OpenVROverlay.new("/nonexistent/libopenvr_api.so")
      overlay.open.should be_false
      overlay.opened?.should be_false
    end
  end
{% end %}

# GDI+ は Windows にしか無い。Windows の CI で、実際に描いて確かめる。
{% if flag?(:windows) %}
  require "../../src/dashboard/gdiplus"

  # 画素 1 つを {R, G, B, A} で取り出す。
  private def gdiplus_pixel(pixels : Bytes, width : Int32, x : Int32, y : Int32) : {UInt8, UInt8, UInt8, UInt8}
    offset = (y * width + x) * 4
    {pixels[offset], pixels[offset + 1], pixels[offset + 2], pixels[offset + 3]}
  end

  describe Dashboard::GdiplusCanvas do
    it "塗った色を RGBA の並びで返す" do
      canvas = Dashboard::GdiplusCanvas.create(64, 32).not_nil!
      canvas.clear(Dashboard::Color.hex(0x112233))
      canvas.fill_rect(8.0, 8.0, 16.0, 16.0, Dashboard::Color.hex(0xaabbcc))

      pixels = canvas.rgba
      pixels.size.should eq 64 * 32 * 4
      gdiplus_pixel(pixels, 64, 0, 0).should eq({0x11_u8, 0x22_u8, 0x33_u8, 0xff_u8})
      gdiplus_pixel(pixels, 64, 16, 16).should eq({0xaa_u8, 0xbb_u8, 0xcc_u8, 0xff_u8})
      # 四角の外は背景のままである。整数の座標を画素の境目に置いているので、縁もにじまない。
      gdiplus_pixel(pixels, 64, 7, 16).should eq({0x11_u8, 0x22_u8, 0x33_u8, 0xff_u8})
      gdiplus_pixel(pixels, 64, 8, 16).should eq({0xaa_u8, 0xbb_u8, 0xcc_u8, 0xff_u8})
    end

    it "文字を描き、幅を測る" do
      canvas = Dashboard::GdiplusCanvas.create(256, 64).not_nil!
      background = Dashboard::Color.hex(0x000000)
      canvas.clear(background)
      blank = canvas.rgba

      canvas.text(8.0, 32.0, "通知 ABC", 20.0, Dashboard::Color.hex(0xffffff))
      canvas.rgba.should_not eq blank

      short = canvas.text_width("通知", 20.0)
      long = canvas.text_width("通知 ABC", 20.0)
      short.should be > 20.0
      short.should be < 60.0
      long.should be > short
      canvas.text_width("", 20.0).should eq 0.0
    end

    it "右揃えの文字は、指定した位置より右へはみ出さない" do
      canvas = Dashboard::GdiplusCanvas.create(256, 64).not_nil!
      canvas.clear(Dashboard::Color.hex(0x000000))
      canvas.text(128.0, 32.0, "バージョン 1.2.3", 16.0, Dashboard::Color.hex(0xffffff), align: Dashboard::Align::Right)

      pixels = canvas.rgba
      drawn = [] of Int32
      64.times do |y|
        256.times { |x| drawn << x unless gdiplus_pixel(pixels, 256, x, y)[0] == 0 }
      end
      drawn.should_not be_empty
      drawn.max.should be <= 129
      drawn.min.should be < 60
    end

    it "無い書体を指定しても、既定の書体で描く" do
      canvas = Dashboard::GdiplusCanvas.create(256, 64).not_nil!
      canvas.font_family = "KxNotifyUtils No Such Font"
      canvas.text_width("ABC", 20.0).should be > 0.0
    end

    it "並べた書体を前から順に試す" do
      Dashboard::GdiplusCanvas.font_candidates("BIZ UDPGothic, Meiryo UI ,,Yu Gothic UI")
        .should eq ["BIZ UDPGothic", "Meiryo UI", "Yu Gothic UI"]

      only = Dashboard::GdiplusCanvas.create(256, 64).not_nil!
      only.font_family = "Segoe UI"
      listed = Dashboard::GdiplusCanvas.create(256, 64).not_nil!
      listed.font_family = "KxNotifyUtils No Such Font, Segoe UI"
      listed.text_width("Dashboard", 20.0).should eq only.text_width("Dashboard", 20.0)
    end

    it "倍率を付けると、同じ座標のまま画素を増やして描く" do
      canvas = Dashboard::GdiplusCanvas.create(64, 32, 2).not_nil!
      canvas.width.should eq 64
      canvas.height.should eq 32
      canvas.pixel_width.should eq 128
      canvas.pixel_height.should eq 64

      background = {0x11_u8, 0x22_u8, 0x33_u8, 0xff_u8}
      filled = {0xaa_u8, 0xbb_u8, 0xcc_u8, 0xff_u8}
      canvas.clear(Dashboard::Color.hex(0x112233))
      canvas.fill_rect(8.0, 8.0, 16.0, 16.0, Dashboard::Color.hex(0xaabbcc))
      pixels = canvas.rgba
      pixels.size.should eq 128 * 64 * 4
      gdiplus_pixel(pixels, 128, 15, 32).should eq background
      gdiplus_pixel(pixels, 128, 16, 32).should eq filled
      gdiplus_pixel(pixels, 128, 47, 32).should eq filled
      gdiplus_pixel(pixels, 128, 48, 32).should eq background

      # 線の太さも倍率に従う。太さ 4 の横線は、画素では 8 行ぶんになる。
      canvas.clear(Dashboard::Color.hex(0x112233))
      canvas.line(0.0, 16.0, 64.0, 16.0, Dashboard::Color.hex(0xaabbcc), 4.0)
      pixels = canvas.rgba
      gdiplus_pixel(pixels, 128, 64, 27).should eq background
      gdiplus_pixel(pixels, 128, 64, 28).should eq filled
      gdiplus_pixel(pixels, 128, 64, 35).should eq filled
      gdiplus_pixel(pixels, 128, 64, 36).should eq background
    end

    it "倍率を付けても、文字の幅は座標の単位で測る" do
      plain = Dashboard::GdiplusCanvas.create(256, 64).not_nil!
      doubled = Dashboard::GdiplusCanvas.create(256, 64, 2).not_nil!
      width = plain.text_width("通知 ABC", 20.0)
      doubled.text_width("通知 ABC", 20.0).should be_close(width, width * 0.1)
    end

    it "タブのアイコンを、角を透かして描く" do
      size = Dashboard::Icon::SIZE
      canvas = Dashboard::GdiplusCanvas.create(size, size).not_nil!
      Dashboard::Icon.render(canvas)

      pixels = canvas.rgba
      # 地は余白を空けて丸めてあり、外側は透ける。
      gdiplus_pixel(pixels, size, 0, 0)[3].should eq 0_u8
      gdiplus_pixel(pixels, size, size // 2, 2)[3].should eq 0_u8
      # 余白の内側は地の色、受け皿の線の上と釣鐘の中は印の色である。
      gdiplus_pixel(pixels, size, size // 2, 14).should eq({0x1f_u8, 0x23_u8, 0x2b_u8, 0xff_u8})
      rim_y = (size * (0.5 + Dashboard::Icon::RIM_Y)).to_i
      gdiplus_pixel(pixels, size, size // 2 + 13, rim_y).should eq({0x5a_u8, 0xa9_u8, 0xff_u8, 0xff_u8})
      gdiplus_pixel(pixels, size, size // 2, size // 2).should eq({0x5a_u8, 0xa9_u8, 0xff_u8, 0xff_u8})
    end

    it "プレリリースのタブのアイコンは、地と印の色を入れ替えて描く" do
      size = Dashboard::Icon::SIZE
      canvas = Dashboard::GdiplusCanvas.create(size, size).not_nil!
      Dashboard::Icon.render(canvas, inverted: true)

      pixels = canvas.rgba
      gdiplus_pixel(pixels, size, 0, 0)[3].should eq 0_u8
      gdiplus_pixel(pixels, size, size // 2, 14).should eq({0x5a_u8, 0xa9_u8, 0xff_u8, 0xff_u8})
      gdiplus_pixel(pixels, size, size // 2, size // 2).should eq({0x1f_u8, 0x23_u8, 0x2b_u8, 0xff_u8})
    end

    it "ダッシュボードの画面を描いて PNG へ書き出す" do
      at = Time.local(2026, 12, 6, 21, 34, 0)
      snapshot = Dashboard::PcPresenter.new(dashboard_translate).snapshot(pc_state(
        health: Dashboard::PcState::Health.new(62, 71),
        recent: [Dashboard::PcRecent.new(at, "Discord", "新しいメッセージが届きました", true)]))
      canvas = Dashboard::GdiplusCanvas.create(Dashboard::View::WIDTH, Dashboard::View::HEIGHT).not_nil!
      dashboard_view.render(canvas, snapshot)

      path = File.tempname("kx-dashboard", ".png")
      begin
        canvas.write_png(path).should be_true
        File.open(path, &.read_string(4)).to_slice.should eq Bytes[0x89, 0x50, 0x4e, 0x47]
      ensure
        File.delete(path) if File.exists?(path)
      end
    end
  end

  require "../../src/dashboard/d3d11_texture"

  describe Dashboard::D3D11Texture do
    # CI のランナーには GPU が無いことがある。読み書きの確認なので、ソフトウェア実装でもよい。
    drivers = [Dashboard::LibD3D11::DRIVER_TYPE_HARDWARE, Dashboard::LibD3D11::DRIVER_TYPE_WARP]

    it "載せた画素が、そのままテクスチャに入る" do
      texture = Dashboard::D3D11Texture.new(drivers)
      pixels = Bytes.new(8 * 4 * 4) { |index| (index * 7 % 256).to_u8 }

      resource = texture.upload(pixels, 8, 4)
      resource.should_not be_nil
      texture.read_back.should eq pixels
    end

    it "同じ大きさで載せ直す間は、同じテクスチャを書き換える" do
      texture = Dashboard::D3D11Texture.new(drivers)
      first = texture.upload(Bytes.new(8 * 4 * 4, 0x11_u8), 8, 4)
      updated = Bytes.new(8 * 4 * 4, 0x22_u8)
      second = texture.upload(updated, 8, 4)

      second.should eq first
      texture.read_back.should eq updated
    end

    it "ダッシュボードの画面の大きさでも載せられる" do
      texture = Dashboard::D3D11Texture.new(drivers)
      size = Dashboard::View::WIDTH * Dashboard::View::HEIGHT * 4
      pixels = Bytes.new(size) { |index| (index % 251).to_u8 }
      texture.upload(pixels, Dashboard::View::WIDTH, Dashboard::View::HEIGHT).should_not be_nil
      texture.read_back.should eq pixels
    end

    it "大きさの合わない画素は載せない" do
      Dashboard::D3D11Texture.new(drivers).upload(Bytes.new(15), 2, 2).should be_nil
    end
  end
{% end %}
