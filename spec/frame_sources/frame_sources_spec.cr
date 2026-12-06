require "../spec_helper"
require "file_utils"
require "../../src/frame_sources/sources"
require "../../src/runtime/i18n"

private class StubBatteryReader < FrameSources::BatteryReader
  property reading : FrameSources::BatteryReading?

  def initialize(@reading = nil)
  end

  def read : FrameSources::BatteryReading?
    @reading
  end
end

private class StubStatusSource < Notify::SourceRepository
  property pending = [] of Notify::Incoming
  getter polls = 0

  def source_id : String
    "service_status"
  end

  def poll_interval : Time::Span
    1.second
  end

  def poll_new : Array(Notify::Incoming)
    @polls += 1
    result = @pending
    @pending = [] of Notify::Incoming
    result
  end
end

private def with_power_supply(&)
  root = File.tempname("kx-power-supply")
  Dir.mkdir_p(root)
  begin
    yield root
  ensure
    FileUtils.rm_rf(root)
  end
end

private def supply(root : String, name : String, values : Hash(String, String)) : Nil
  directory = File.join(root, name)
  Dir.mkdir_p(directory)
  values.each { |key, value| File.write(File.join(directory, key), "#{value}\n") }
end

private def monitor_with(reader, low = 20, critical = 10)
  FrameSources::BatteryMonitor.new(reader, low, critical)
end

private def discharging(percent)
  FrameSources::BatteryReading.new(percent, false)
end

private def frame_sources_translate
  ->(key : String, vars : Hash(String, String)) { Runtime::I18n.t(key, vars) }
end

private def battery_source(reader, enabled = true, low = 20, critical = 10)
  FrameSources::BatterySource.new(reader, frame_sources_translate, enabled, low, critical)
end

describe FrameSources::SysfsBatteryReader do
  it "本体のバッテリーの残量と、放電中かを読む" do
    with_power_supply do |root|
      supply(root, "AC", {"type" => "Mains"})
      supply(root, "BAT0", {"type" => "Battery", "capacity" => "64", "status" => "Discharging"})

      FrameSources::SysfsBatteryReader.new(root).read.should eq FrameSources::BatteryReading.new(64, false)
    end
  end

  it "放電中でなければ充電中として扱う" do
    with_power_supply do |root|
      %w[Charging Full].each do |status|
        supply(root, "BAT0", {"type" => "Battery", "capacity" => "90", "status" => status})
        FrameSources::SysfsBatteryReader.new(root).read.should eq FrameSources::BatteryReading.new(90, true)
      end
    end
  end

  it "周辺機器のバッテリーは本体として読まない" do
    with_power_supply do |root|
      supply(root, "controller", {"type" => "Battery", "scope" => "Device", "capacity" => "5", "status" => "Discharging"})
      FrameSources::SysfsBatteryReader.new(root).read.should be_nil

      supply(root, "main", {"type" => "Battery", "capacity" => "50", "status" => "Discharging"})
      FrameSources::SysfsBatteryReader.new(root).read.should eq FrameSources::BatteryReading.new(50, false)
    end
  end

  it "バッテリーが無いか読めなければ nil を返す" do
    FrameSources::SysfsBatteryReader.new("/nonexistent/power_supply").read.should be_nil
    with_power_supply do |root|
      supply(root, "BAT0", {"type" => "Battery", "capacity" => "unknown", "status" => "Discharging"})
      FrameSources::SysfsBatteryReader.new(root).read.should be_nil
    end
  end
end

describe FrameSources::BatteryMonitor do
  it "しきい値を下へまたいだときに 1 回だけ知らせる" do
    reader = StubBatteryReader.new(discharging(25))
    monitor = monitor_with(reader)
    monitor.poll.should be_nil

    reader.reading = discharging(20)
    monitor.poll.should eq FrameSources::BatteryMonitor::Notice.new(FrameSources::BatteryMonitor::Level::Low, 20)

    reader.reading = discharging(18)
    monitor.poll.should be_nil

    reader.reading = discharging(10)
    monitor.poll.should eq FrameSources::BatteryMonitor::Notice.new(FrameSources::BatteryMonitor::Level::Critical, 10)

    reader.reading = discharging(4)
    monitor.poll.should be_nil
  end

  it "起動した時点で既に少なければ、その段階を知らせる" do
    monitor = monitor_with(StubBatteryReader.new(discharging(7)))
    monitor.poll.try(&.level).should eq FrameSources::BatteryMonitor::Level::Critical
  end

  it "しきい値の付近で上下しても知らせ直さない" do
    reader = StubBatteryReader.new(discharging(20))
    monitor = monitor_with(reader)
    monitor.poll.should_not be_nil

    reader.reading = discharging(22)
    monitor.poll.should be_nil
    reader.reading = discharging(20)
    monitor.poll.should be_nil
  end

  it "十分に戻ってから下がれば、もう一度知らせる" do
    reader = StubBatteryReader.new(discharging(20))
    monitor = monitor_with(reader)
    monitor.poll.should_not be_nil

    reader.reading = discharging(25)
    monitor.poll.should be_nil
    reader.reading = discharging(19)
    monitor.poll.should_not be_nil
  end

  it "充電中は知らせず、充電をやめて少なければ知らせる" do
    reader = StubBatteryReader.new(FrameSources::BatteryReading.new(5, true))
    monitor = monitor_with(reader)
    monitor.poll.should be_nil

    reader.reading = discharging(5)
    monitor.poll.try(&.level).should eq FrameSources::BatteryMonitor::Level::Critical
  end

  it "読めなければ何もしない" do
    monitor = monitor_with(StubBatteryReader.new)
    monitor.poll.should be_nil
    monitor.last.should be_nil
  end
end

describe FrameSources::BatterySource do
  before_each { Runtime::I18n.locale = "ja" }

  it "バッテリーが少なくなったら、中継へ渡す通知を返す" do
    source = battery_source(StubBatteryReader.new(discharging(15)))

    incoming = source.poll_new
    incoming.size.should eq 1
    incoming.first.source.should eq FrameSources::BATTERY_SOURCE_ID
    incoming.first.app_id.should eq FrameSources::BATTERY_APP_ID
    incoming.first.app_name.should eq "Steam Frame のバッテリー"
    incoming.first.title.should eq "残量が少なくなっています"
    incoming.first.body.should eq "残り 15% です。"
    incoming.first.icon.should eq Notify::Icon.builtin("warning")
    source.reading.should eq discharging(15)
    source.poll_new.should be_empty
  end

  it "2 回目の残量では、強いほうのアイコンにする" do
    incoming = battery_source(StubBatteryReader.new(discharging(5))).poll_new
    incoming.first.title.should eq "まもなく切れます"
    incoming.first.icon.should eq Notify::Icon.builtin("error")
  end

  it "通知を切っていても残量は読み続け、通知は返さない" do
    source = battery_source(StubBatteryReader.new(discharging(15)), enabled: false)

    source.poll_new.should be_empty
    source.reading.should eq discharging(15)
  end

  it "設定を変えると、新しいしきい値で最初から判断する。直近の残量は引き継ぐ" do
    reader = StubBatteryReader.new(discharging(25))
    source = battery_source(reader)
    source.poll_new.should be_empty

    source.configure(true, 30, 10)
    source.reading.should eq discharging(25)
    source.poll_new.size.should eq 1
  end
end

describe FrameSources::BatteryMessageBuilder do
  it "表示時間が短い設定でも、読める長さまで延ばす" do
    builder = FrameSources::BatteryMessageBuilder.new(Fakes::Icons.new)
    incoming = Notify::Incoming.new(FrameSources::BATTERY_SOURCE_ID, FrameSources::BATTERY_APP_ID, "バッテリー", "少ない", "残り 15%")
    defaults = Config::Defaults.new

    builder.build(incoming, defaults.to_resolved).timeout.should eq FrameSources::BatteryMessageBuilder::MIN_TIMEOUT
    defaults.timeout = 12.0
    message = builder.build(incoming, defaults.to_resolved)
    message.timeout.should eq 12.0
    message.title.should eq "バッテリー: 少ない"
  end
end

describe FrameSources::DeferredSource do
  it "PC 版がつないでいなければ、通知をそのまま返す" do
    status = StubStatusSource.new
    status.pending = [Notify::Incoming.new("service_status", "vrchat", "VRChat", "一部障害", "一部で障害が発生しています")]
    source = FrameSources::DeferredSource.new(status, -> { false })

    source.deferring?.should be_false
    source.source_id.should eq "service_status"
    source.poll_interval.should eq 1.second
    source.poll_new.map(&.title).should eq ["一部障害"]
  end

  it "PC 版がつないでいる間は、内側を読み続けたうえで通知を返さない" do
    status = StubStatusSource.new
    status.pending = [Notify::Incoming.new("service_status", "vrchat", "VRChat", "一部障害", "一部で障害が発生しています")]
    source = FrameSources::DeferredSource.new(status, -> { true })

    source.deferring?.should be_true
    source.poll_new.should be_empty
    status.polls.should eq 1
    # 捨てた通知は、PC 版が切れたあとにも出てこない。
    source.poll_new.should be_empty
  end
end
