require "../spec_helper"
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

  def visible?(handle : UInt64) : Bool
    true
  end

  def quit_requested? : Bool
    quit?
  end
end

private def dashboard_snapshot(
  xsoverlay = true, relay = true, clients = 0, battery : Dashboard::BatteryStatus? = nil,
  suppressing = false, recent = [] of Dashboard::RecentEntry,
)
  Dashboard::Snapshot.new(
    version: "1.2.3", xsoverlay_connected: xsoverlay, relay_enabled: relay, relay_port: 42071,
    pc_clients: clients, battery: battery, suppressing: suppressing, recent: recent)
end

private def dashboard_view
  Dashboard::View.new(->(key : String, vars : Hash(String, String)) { Runtime::I18n.t(key, vars) })
end

private def rendered(snapshot) : Array(String)
  canvas = Dashboard::RecordingCanvas.new
  dashboard_view.render(canvas, snapshot)
  canvas.texts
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

describe Dashboard::View do
  it "接続の状態と版を出す" do
    texts = rendered(dashboard_snapshot(clients: 1))
    texts.should contain("バージョン 1.2.3")
    texts.should contain("接続しています")
    texts.should contain("1 台が接続しています")
    texts.should contain("読み取れません")
  end

  it "XSOverlay に接続できていないことと、PC 版を待っていることを出す" do
    texts = rendered(dashboard_snapshot(xsoverlay: false))
    texts.should contain("接続できません")
    texts.should contain("接続待ち（ポート 42071）")
  end

  it "中継が無効ならそう出す" do
    rendered(dashboard_snapshot(relay: false)).should contain("無効にしています")
  end

  it "バッテリーの残量と充電中かを出す" do
    rendered(dashboard_snapshot(battery: Dashboard::BatteryStatus.new(64, false))).should contain("64%")
    rendered(dashboard_snapshot(battery: Dashboard::BatteryStatus.new(64, true))).should contain("64%（充電中）")
  end

  it "直近の通知を、出どころと時刻を付けて出す" do
    at = Time.local(2026, 12, 6, 21, 34, 0)
    texts = rendered(dashboard_snapshot(recent: [
      Dashboard::RecentEntry.new(at, "Discord: 新着", Dashboard::RecentEntry::Origin::Pc),
      Dashboard::RecentEntry.new(at, "バッテリー", Dashboard::RecentEntry::Origin::Frame),
    ]))
    texts.should contain("21:34")
    texts.should contain("Discord: 新着")
    texts.should contain("PC")
    texts.should contain("Frame")
    texts.should_not contain("通知はまだありません。")
  end

  it "通知が無ければそう出す" do
    rendered(dashboard_snapshot).should contain("通知はまだありません。")
  end

  it "PC 版に任せている間はそう出す" do
    rendered(dashboard_snapshot(suppressing: true)).should contain("障害検知の通知は PC 版に任せています")
    rendered(dashboard_snapshot).should_not contain("障害検知の通知は PC 版に任せています")
  end

  it "枠に収まらない件名は末尾を切る" do
    at = Time.local(2026, 12, 6, 21, 34, 0)
    long = "あ" * 300
    texts = rendered(dashboard_snapshot(recent: [Dashboard::RecentEntry.new(at, long, Dashboard::RecentEntry::Origin::Pc)]))
    cut = texts.find!(&.starts_with?("あ"))
    cut.should end_with("…")
    cut.size.should be < long.size
  end

  it "とても長い件名でも、測る回数は件名の長さに比例しない" do
    at = Time.local(2026, 12, 6, 21, 34, 0)
    long = "あ" * 200_000
    elapsed = Time.measure do
      texts = rendered(dashboard_snapshot(recent: [Dashboard::RecentEntry.new(at, long, Dashboard::RecentEntry::Origin::Pc)]))
      texts.find!(&.starts_with?("あ")).should end_with("…")
    end
    elapsed.should be < 2.seconds
  end

  it "枠に入り切らない行は描かない" do
    at = Time.local(2026, 12, 6, 21, 34, 0)
    entries = Array.new(20) { |index| Dashboard::RecentEntry.new(at, "通知 #{index}", Dashboard::RecentEntry::Origin::Pc) }
    texts = rendered(dashboard_snapshot(recent: entries))
    texts.should contain("通知 0")
    texts.should_not contain("通知 19")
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

  it "libcairo が無ければ、タブを消して以後は何もしない" do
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
