require "../spec_helper"
require "file_utils"
require "../../src/frame_sources/runner"
require "../../src/runtime/i18n"

private class StubBatteryReader < FrameSources::BatteryReader
  property reading : FrameSources::BatteryReading?

  def initialize(@reading = nil)
  end

  def read : FrameSources::BatteryReading?
    @reading
  end
end

private class RecordingSink < Notify::PostRepository
  getter messages = [] of Notify::Message
  property? connected : Bool = true

  def sink_id : String
    "recording"
  end

  def send_message(message : Notify::Message) : Bool
    return false unless connected?
    @messages << message
    true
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

private def runner_with(sink, battery = nil, status = nil, pc_connected = false, sent = [] of Notify::Message)
  FrameSources::Runner.new(
    sink, battery, status,
    ->(key : String, vars : Hash(String, String)) { Runtime::I18n.t(key, vars) },
    -> { pc_connected },
    ->(message : Notify::Message) { sent << message; nil },
  )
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

describe FrameSources::Runner do
  it "バッテリーが少なくなったら通知を送り、送ったことを伝える" do
    sink = RecordingSink.new
    sent = [] of Notify::Message
    runner = runner_with(sink, battery: monitor_with(StubBatteryReader.new(discharging(15))), sent: sent)

    runner.tick
    sink.messages.size.should eq 1
    sink.messages.first.title.should eq "Steam Frame のバッテリーが少なくなっています"
    sink.messages.first.body.should eq "残り 15% です。"
    sent.size.should eq 1
    runner.battery_reading.should eq discharging(15)
  end

  it "障害検知を差し替えても、知らせ済みの残量をもう一度は知らせない" do
    sink = RecordingSink.new
    runner = runner_with(sink, battery: monitor_with(StubBatteryReader.new(discharging(15))), status: StubStatusSource.new)
    now = Time.instant
    runner.tick(now)
    sink.messages.size.should eq 1

    replaced = StubStatusSource.new
    runner.status = replaced
    runner.tick(now + 2.minutes)
    sink.messages.size.should eq 1
    replaced.polls.should be > 0

    runner.status = nil
    runner.suppressing?.should be_false
  end

  it "バッテリーの監視を差し替えると、新しいしきい値ですぐに確かめる" do
    reader = StubBatteryReader.new(discharging(25))
    sink = RecordingSink.new
    runner = runner_with(sink, battery: monitor_with(reader))
    now = Time.instant
    runner.tick(now)
    sink.messages.should be_empty

    runner.battery = monitor_with(reader, low: 30)
    runner.tick(now + 1.second)
    sink.messages.size.should eq 1
  end

  it "バッテリーは決めた間隔でだけ読む" do
    reader = StubBatteryReader.new(discharging(50))
    sink = RecordingSink.new
    runner = runner_with(sink, battery: monitor_with(reader))
    now = Time.instant
    runner.tick(now)

    reader.reading = discharging(5)
    runner.tick(now + 1.second)
    sink.messages.should be_empty

    runner.tick(now + FrameSources::Runner::BATTERY_INTERVAL + 1.second)
    sink.messages.size.should eq 1
    sink.messages.first.title.should eq "Steam Frame のバッテリーがまもなく切れます"
  end

  it "XSOverlay へ渡せなかった通知は、送ったことにしない" do
    sink = RecordingSink.new
    sink.connected = false
    sent = [] of Notify::Message
    runner = runner_with(sink, battery: monitor_with(StubBatteryReader.new(discharging(15))), sent: sent)

    runner.tick
    sent.should be_empty
  end

  it "PC 版がつないでいなければ、障害検知の通知を自分で出す" do
    sink = RecordingSink.new
    status = StubStatusSource.new
    status.pending = [Notify::Incoming.new("service_status", "vrchat", "VRChat", "一部障害", "一部で障害が発生しています")]
    runner = runner_with(sink, status: status)

    runner.suppressing?.should be_false
    runner.tick
    sink.messages.map(&.title).should eq ["VRChat: 一部障害"]
  end

  it "PC 版がつないでいる間は、配信を読み続けたうえで通知を出さない" do
    sink = RecordingSink.new
    status = StubStatusSource.new
    status.pending = [Notify::Incoming.new("service_status", "vrchat", "VRChat", "一部障害", "一部で障害が発生しています")]
    runner = runner_with(sink, status: status, pc_connected: true)

    runner.suppressing?.should be_true
    runner.tick
    status.polls.should eq 1
    sink.messages.should be_empty
  end

  it "PC 版がつないでいても、バッテリーの通知は出す" do
    sink = RecordingSink.new
    runner = runner_with(sink, battery: monitor_with(StubBatteryReader.new(discharging(15))), pc_connected: true)

    runner.tick
    sink.messages.size.should eq 1
  end

  it "障害検知を使っていなければ、任せている扱いにしない" do
    runner_with(RecordingSink.new, pc_connected: true).suppressing?.should be_false
  end
end
