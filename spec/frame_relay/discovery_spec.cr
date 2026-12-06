require "../spec_helper"
require "../../src/frame_relay/discovery"

describe FrameRelay::Advertiser do
  it "サービスの PTR の問い合わせに応える" do
    advertiser = FrameRelay::Advertiser.new(42071, "1.2.3", "frame.local")
    response = advertiser.answer(Mdns.query(FrameRelay::SERVICE))

    response.should_not be_nil
    Mdns.find_port(response.not_nil!, FrameRelay::INSTANCE).should eq 42071
  end

  it "別のサービスの問い合わせには応えない" do
    advertiser = FrameRelay::Advertiser.new(42071, "1.2.3", "frame.local")

    advertiser.answer(Mdns.query("_oscjson._tcp.local")).should be_nil
  end

  it "応答と、崩れたパケットには応えない" do
    advertiser = FrameRelay::Advertiser.new(42071, "1.2.3", "frame.local")
    announcement = Mdns.announcement(FrameRelay::SERVICE, FrameRelay::INSTANCE, "frame.local", 42071, [] of String)

    advertiser.answer(announcement).should be_nil
    advertiser.answer(Bytes.new(3)).should be_nil
  end
end

describe FrameRelay::MdnsLocator do
  it "名乗っている中継を見つけ、応答の送信元とポートを返す" do
    # 5353 番と実際のグループは使わない。空きポートで待ち受け、そこへ直接問い合わせる。
    advertiser = FrameRelay::Advertiser.new(42071, "1.2.3", "frame.local", bind_port: 0, join_group: false)
    advertiser.start.should be_true
    port = advertiser.local_port.not_nil!

    locator = FrameRelay::MdnsLocator.new(Socket::IPAddress.new("127.0.0.1", port))
    location = locator.locate

    location.should eq FrameRelay::Location.new("127.0.0.1", 42071)
  ensure
    advertiser.try(&.stop)
  end

  it "応える相手がいなければ、期限で nil を返す" do
    silent = UDPSocket.new
    silent.bind("127.0.0.1", 0)
    port = silent.local_address.port

    locator = FrameRelay::MdnsLocator.new(Socket::IPAddress.new("127.0.0.1", port), 50.milliseconds)

    locator.locate.should be_nil
  ensure
    silent.try(&.close)
  end
end
