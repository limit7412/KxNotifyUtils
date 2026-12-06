require "../spec_helper"
require "../../src/xsoverlay/routing_repository"

# 開始と停止を記録する通知先。
private class RecordingSink < Fakes::Sink
  getter? started : Bool = false
  getter? stopped : Bool = false

  def start : Nil
    @started = true
  end

  def stop : Nil
    @stopped = true
  end
end

private def routed_message
  Notify::Message.new(
    title: "Discord: 件名",
    body: "本文",
    icon: Notify::Icon.builtin("default"),
    timeout: 6.5,
    sound: "default",
    volume: 0.7,
    source_app: "KxNotifyUtils",
  )
end

# pc_connected に nil を渡すと、PC へ UDP で送る設定と同じく接続の有無が分からない状態になる。
private def routing(destination : XSOverlay::Destination, frame_hmd : Bool, pc_connected : Bool? = true)
  pc = RecordingSink.new("pc")
  frame = RecordingSink.new("frame")
  connected = pc_connected.nil? ? nil : -> { pc_connected }
  repository = XSOverlay::RoutingRepository.new(destination, pc, frame, -> { frame_hmd }, connected)
  {repository, pc, frame}
end

describe XSOverlay::RoutingRepository do
  describe "#pc_connected" do
    it "PC の XSOverlay に届く状態かを返し、分からないときは nil を返す" do
      routing(XSOverlay::Destination::Auto, frame_hmd: false, pc_connected: true)[0].pc_connected.should be_true
      routing(XSOverlay::Destination::Auto, frame_hmd: false, pc_connected: false)[0].pc_connected.should be_false
      routing(XSOverlay::Destination::Auto, frame_hmd: false, pc_connected: nil)[0].pc_connected.should be_nil
    end
  end

  describe "destination が pc のとき" do
    it "HMD が Frame でも PC へ送る" do
      repository, pc, frame = routing(XSOverlay::Destination::Pc, frame_hmd: true, pc_connected: false)

      repository.send_message(routed_message).should be_true
      pc.sent.size.should eq 1
      frame.sent.should be_empty
    end

    it "PC 宛てだけを始める" do
      repository, pc, frame = routing(XSOverlay::Destination::Pc, frame_hmd: false)
      repository.start

      pc.started?.should be_true
      frame.started?.should be_false
    end
  end

  describe "destination が frame のとき" do
    it "PC に接続できていても Frame へ送る" do
      repository, pc, frame = routing(XSOverlay::Destination::Frame, frame_hmd: false, pc_connected: true)

      repository.send_message(routed_message).should be_true
      frame.sent.size.should eq 1
      pc.sent.should be_empty
    end

    it "Frame 宛てだけを始める" do
      repository, pc, frame = routing(XSOverlay::Destination::Frame, frame_hmd: false)
      repository.start

      frame.started?.should be_true
      pc.started?.should be_false
    end
  end

  describe "destination が auto のとき" do
    it "PC に接続できていれば、HMD が Frame でも PC へ送る" do
      repository, pc, frame = routing(XSOverlay::Destination::Auto, frame_hmd: true, pc_connected: true)

      repository.send_message(routed_message).should be_true
      pc.sent.size.should eq 1
      frame.sent.should be_empty
    end

    it "PC に接続できず HMD が Frame なら Frame へ送る" do
      repository, pc, frame = routing(XSOverlay::Destination::Auto, frame_hmd: true, pc_connected: false)

      repository.send_message(routed_message).should be_true
      frame.sent.size.should eq 1
      pc.sent.should be_empty
    end

    it "PC に接続できず HMD も Frame でなければ、Frame へは送らない" do
      repository, pc, frame = routing(XSOverlay::Destination::Auto, frame_hmd: false, pc_connected: false)
      pc.fail = true

      repository.send_message(routed_message).should be_false
      frame.sent.should be_empty
    end

    it "PC への接続の有無が分からなければ HMD で決める" do
      repository, pc, frame = routing(XSOverlay::Destination::Auto, frame_hmd: true, pc_connected: nil)
      repository.send_message(routed_message).should be_true
      frame.sent.size.should eq 1
      pc.sent.should be_empty

      repository, pc, frame = routing(XSOverlay::Destination::Auto, frame_hmd: false, pc_connected: nil)
      repository.send_message(routed_message).should be_true
      pc.sent.size.should eq 1
      frame.sent.should be_empty
    end

    it "通知ごとに判断し直す" do
      frame_hmd = false
      pc = RecordingSink.new("pc")
      frame = RecordingSink.new("frame")
      repository = XSOverlay::RoutingRepository.new(
        XSOverlay::Destination::Auto, pc, frame, -> { frame_hmd }, -> { false })

      repository.send_message(routed_message)
      frame_hmd = true
      repository.send_message(routed_message)

      pc.sent.size.should eq 1
      frame.sent.size.should eq 1
    end

    it "Frame 宛ては始めず、PC 宛てだけを始める" do
      repository, pc, frame = routing(XSOverlay::Destination::Auto, frame_hmd: false)
      repository.start

      pc.started?.should be_true
      frame.started?.should be_false
    end
  end

  it "止めるときは両方を止める" do
    repository, pc, frame = routing(XSOverlay::Destination::Auto, frame_hmd: false)
    repository.stop

    pc.stopped?.should be_true
    frame.stopped?.should be_true
  end

  describe "中継があるとき" do
    it "Frame へ送るときは、中継に接続できていれば中継へ送る" do
      pc = RecordingSink.new("pc")
      frame = RecordingSink.new("frame")
      relay = RecordingSink.new("relay")
      repository = XSOverlay::RoutingRepository.new(
        XSOverlay::Destination::Frame, pc, frame, -> { false }, nil, relay, -> { true })

      repository.send_message(routed_message).should be_true
      relay.sent.size.should eq 1
      frame.sent.should be_empty
      pc.sent.should be_empty
    end

    it "中継に接続できていなければ UDP で送る" do
      pc = RecordingSink.new("pc")
      frame = RecordingSink.new("frame")
      relay = RecordingSink.new("relay")
      repository = XSOverlay::RoutingRepository.new(
        XSOverlay::Destination::Frame, pc, frame, -> { false }, nil, relay, -> { false })

      repository.send_message(routed_message).should be_true
      frame.sent.size.should eq 1
      relay.sent.should be_empty
    end

    it "中継への送信に失敗したら UDP で送り直す" do
      pc = RecordingSink.new("pc")
      frame = RecordingSink.new("frame")
      relay = RecordingSink.new("relay")
      relay.fail = true
      repository = XSOverlay::RoutingRepository.new(
        XSOverlay::Destination::Frame, pc, frame, -> { false }, nil, relay, -> { true })

      repository.send_message(routed_message).should be_true
      frame.sent.size.should eq 1
    end

    it "auto では、PC に接続できていれば中継を使わない" do
      pc = RecordingSink.new("pc")
      frame = RecordingSink.new("frame")
      relay = RecordingSink.new("relay")
      repository = XSOverlay::RoutingRepository.new(
        XSOverlay::Destination::Auto, pc, frame, -> { true }, -> { true }, relay, -> { true })

      repository.route.should eq XSOverlay::RoutingRepository::Route::Pc
      repository.send_message(routed_message).should be_true
      pc.sent.size.should eq 1
      relay.sent.should be_empty
    end

    it "auto では、PC に接続できず HMD が Frame なら中継へ送る" do
      pc = RecordingSink.new("pc")
      frame = RecordingSink.new("frame")
      relay = RecordingSink.new("relay")
      repository = XSOverlay::RoutingRepository.new(
        XSOverlay::Destination::Auto, pc, frame, -> { true }, -> { false }, relay, -> { true })

      repository.route.should eq XSOverlay::RoutingRepository::Route::FrameRelay
    end

    it "auto と frame では中継を始め、pc では始めない" do
      started = {XSOverlay::Destination::Auto, XSOverlay::Destination::Frame, XSOverlay::Destination::Pc}.map do |destination|
        relay = RecordingSink.new("relay")
        repository = XSOverlay::RoutingRepository.new(
          destination, RecordingSink.new("pc"), RecordingSink.new("frame"), -> { false }, nil, relay, -> { false })
        repository.start
        relay.started?
      end

      started.should eq({true, true, false})
    end

    it "止めるときは中継も止める" do
      relay = RecordingSink.new("relay")
      repository = XSOverlay::RoutingRepository.new(
        XSOverlay::Destination::Auto, RecordingSink.new("pc"), RecordingSink.new("frame"), -> { false }, nil, relay, -> { false })
      repository.stop

      relay.stopped?.should be_true
    end
  end

  describe ".build" do
    it "共有トークンが空なら中継を作らず、Frame へは UDP で送る" do
      settings = XSOverlay::Settings.from_json(%({"destination": "frame", "frame_host": "127.0.0.1"}))
      repository = XSOverlay::RoutingRepository.build(settings, -> { false })

      repository.route.should eq XSOverlay::RoutingRepository::Route::FrameUdp
    end

    it "Frame 宛ては frame_host と udp_port へ UDP で送る" do
      listener = UDPSocket.new
      listener.bind "127.0.0.1", 0
      port = listener.local_address.port
      settings = XSOverlay::Settings.from_json(
        {"destination" => "frame", "frame_host" => "127.0.0.1", "udp_port" => port, "websocket_port" => 1}.to_json)

      repository = XSOverlay::RoutingRepository.build(settings, -> { false })
      repository.start
      repository.send_message(routed_message).should be_true

      payload, _ = listener.receive
      JSON.parse(payload)["messageType"].as_i.should eq 1
    ensure
      repository.try(&.stop)
      listener.try(&.close)
    end
  end
end
