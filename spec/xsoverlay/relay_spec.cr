require "../spec_helper"
require "http/server"
require "../../src/frame_relay/server"
require "../../src/xsoverlay/relay_repository"

private TOKEN = "0123456789abcdef0123456789abcdef"

# 決まった場所を返す Locator。nil を渡すと、見つからなかった状態になる。
private class FixedLocator < FrameRelay::Locator
  property location : FrameRelay::Location?
  getter calls = 0

  def initialize(@location : FrameRelay::Location? = nil)
  end

  def locate : FrameRelay::Location?
    @calls += 1
    @location
  end
end

private def relay_settings(frame_host = "frame.local", port = 42071, token = TOKEN) : XSOverlay::Settings
  XSOverlay::Settings.from_json(
    {"frame_host" => frame_host, "frame_relay_port" => port, "frame_token" => token}.to_json)
end

private def relay_message
  Notify::Message.new(
    title: "Discord: 件名",
    body: "本文",
    icon: Notify::Icon.base64("A" * 4000),
    timeout: 6.5,
    sound: "default",
    volume: 0.7,
    source_app: "KxNotifyUtils",
  )
end

private def relay_wait_until(timeout = 3.seconds, &block : -> Bool) : Bool
  deadline = Time.instant + timeout
  until block.call
    return false if Time.instant > deadline
    sleep 5.milliseconds
  end
  true
end

describe XSOverlay::RelayRepository do
  describe "#endpoint" do
    it "mDNS で見つけた場所へ、トークンを付けてつなぐ" do
      locator = FixedLocator.new(FrameRelay::Location.new("192.168.1.8", 42099))
      repository = XSOverlay::RelayRepository.new(relay_settings, locator, "1.0.0")

      repository.endpoint.should eq "ws://192.168.1.8:42099/?client=KxNotifyUtils&token=#{TOKEN}"
    end

    it "見つからなければ、設定のホストとポートへつなぐ" do
      repository = XSOverlay::RelayRepository.new(relay_settings("my-frame.local", 42071), FixedLocator.new, "1.0.0")

      repository.endpoint.should eq "ws://my-frame.local:42071/?client=KxNotifyUtils&token=#{TOKEN}"
    end

    it "IPv6 のアドレスは角括弧で囲む" do
      locator = FixedLocator.new(FrameRelay::Location.new("fe80::1", 42071))
      repository = XSOverlay::RelayRepository.new(relay_settings, locator, "1.0.0")

      repository.endpoint.should start_with "ws://[fe80::1]:42071/"
    end
  end

  it "中継を通して、アイコン付きの通知が XSOverlay まで届く" do
    received = Channel(String).new(4)
    handler = HTTP::WebSocketHandler.new do |socket, _context|
      socket.on_message { |text| received.send(text) }
    end
    xsoverlay = HTTP::Server.new([handler])
    xsoverlay_port = xsoverlay.bind_tcp("127.0.0.1", 0).port
    spawn { xsoverlay.listen }

    upstream_settings = XSOverlay::Settings.new
    upstream_settings.host = "127.0.0.1"
    upstream_settings.websocket_port = xsoverlay_port
    upstream = XSOverlay::WebsocketRepository.new(upstream_settings)
    server = FrameRelay::Server.new(upstream, TOKEN, 0, "1.0.0", "127.0.0.1")
    upstream.start
    relay_wait_until { upstream.connected? }.should be_true
    port = server.start

    locator = FixedLocator.new(FrameRelay::Location.new("127.0.0.1", port))
    repository = XSOverlay::RelayRepository.new(relay_settings, locator, "1.0.0")
    repository.start
    relay_wait_until { repository.connected? }.should be_true

    repository.send_message(relay_message).should be_true
    envelope = JSON.parse(received.receive)
    notification = JSON.parse(envelope["jsonData"].as_s)
    notification["title"].as_s.should eq "Discord: 件名"
    notification["useBase64Icon"].as_bool.should be_true
    notification["icon"].as_s.size.should eq 4000
  ensure
    repository.try(&.stop)
    server.try(&.stop)
    upstream.try(&.stop)
    xsoverlay.try(&.close)
  end

  it "中継の版が違えば知らせ、同じなら知らせない" do
    mismatches = [] of String
    versions = ["2.0.0", "1.0.0"]
    versions.each do |relay_version|
      handler = HTTP::WebSocketHandler.new do |socket, _context|
        socket.send(FrameRelay::Hello.new(relay_version).to_envelope)
      end
      server = HTTP::Server.new([handler])
      port = server.bind_tcp("127.0.0.1", 0).port
      spawn { server.listen }

      locator = FixedLocator.new(FrameRelay::Location.new("127.0.0.1", port))
      repository = XSOverlay::RelayRepository.new(relay_settings, locator, "1.0.0")
      repository.on_version_mismatch = ->(version : String) { mismatches << version; nil }
      repository.start
      relay_wait_until { repository.relay_version == relay_version }.should be_true
      repository.stop
      server.close
    end

    mismatches.should eq ["2.0.0"]
  end

  it "トークンが違えば接続できない" do
    upstream = XSOverlay::WebsocketRepository.new(XSOverlay::Settings.new)
    server = FrameRelay::Server.new(upstream, "ffffffffffffffffffffffffffffffff", 0, "1.0.0", "127.0.0.1")
    port = server.start

    locator = FixedLocator.new(FrameRelay::Location.new("127.0.0.1", port))
    repository = XSOverlay::RelayRepository.new(relay_settings, locator, "1.0.0")
    repository.start
    relay_wait_until { locator.calls > 0 }.should be_true
    sleep 50.milliseconds

    repository.connected?.should be_false
    repository.send_message(relay_message).should be_false
  ensure
    repository.try(&.stop)
    server.try(&.stop)
  end
end
