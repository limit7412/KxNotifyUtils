require "../spec_helper"
require "socket"
require "../../src/frame/relay_host"

private HOST_TOKEN = "0123456789abcdef0123456789abcdef"

# どこにもつながない XSOverlay への接続。中継は start を呼ばなくても待ち受けられる。
private def host_upstream : XSOverlay::WebsocketRepository
  settings = XSOverlay::Settings.new
  settings.host = "127.0.0.1"
  XSOverlay::WebsocketRepository.new(settings)
end

# mDNS で名乗らない中継の受け持ち。spec から LAN へパケットを出さないためである。
private def relay_host(advertised = [] of Int32) : Frame::RelayHost
  Frame::RelayHost.new(
    host_upstream, "1.2.3", ->(_text : String) { },
    ->(port : Int32) { advertised << port; nil.as(FrameRelay::Advertiser?) },
    "127.0.0.1")
end

private def relay_section(port : Int32, token = HOST_TOKEN, enabled = true) : Frame::RelaySection
  section = Frame::RelaySection.new
  section.enabled = enabled
  section.port = port
  section.token = token
  section
end

# ほかのプログラムが待ち受けているポートを用意する。XSOverlay が 42071 を使っている状況の代わりである。
private def occupied(&)
  blocker = TCPServer.new("127.0.0.1", 0)
  begin
    yield blocker.local_address.port, blocker
  ensure
    blocker.close rescue nil
  end
end

describe Frame::RelayHost do
  it "ポートが空いていれば待ち受け、名乗る" do
    advertised = [] of Int32
    host = relay_host(advertised)
    begin
      host.start(relay_section(0)).should be_true
      host.listening?.should be_true
      host.enabled?.should be_true
      advertised.should eq [host.server.not_nil!.port]
    ensure
      host.stop
    end
  end

  it "ポートを使われていても例外を出さず、待ち受けられていない状態で続ける" do
    occupied do |port, _blocker|
      advertised = [] of Int32
      host = relay_host(advertised)

      host.start(relay_section(port)).should be_false

      host.enabled?.should be_true
      host.listening?.should be_false
      host.client_count.should eq 0
      host.port.should eq port
      # 待ち受けていないポートは名乗らない。名乗ると、PC 版がつながらない相手へつなぎに行く。
      advertised.should be_empty
      host.stop
    end
  end

  it "ポートが空いたら、間隔を空けて取り直す" do
    occupied do |port, blocker|
      advertised = [] of Int32
      host = relay_host(advertised)
      now = Time.instant
      begin
        host.start(relay_section(port), now)
        blocker.close

        # 間隔が過ぎるまでは試さない。
        host.tick(now + Frame::RelayHost::RETRY_INTERVAL - 1.second)
        host.listening?.should be_false

        host.tick(now + Frame::RelayHost::RETRY_INTERVAL)
        host.listening?.should be_true
        advertised.should eq [port]
      ensure
        host.stop
      end
    end
  end

  it "使われたままなら、取り直しを続ける" do
    occupied do |port, blocker|
      host = relay_host
      now = Time.instant
      begin
        host.start(relay_section(port), now)
        host.tick(now + Frame::RelayHost::RETRY_INTERVAL)
        host.listening?.should be_false

        blocker.close
        host.tick(now + Frame::RelayHost::RETRY_INTERVAL * 2)
        host.listening?.should be_true
      ensure
        host.stop
      end
    end
  end

  it "止めたあとは取り直さない" do
    occupied do |port, blocker|
      host = relay_host
      now = Time.instant
      host.start(relay_section(port), now)
      host.stop
      blocker.close

      host.tick(now + Frame::RelayHost::RETRY_INTERVAL)

      host.listening?.should be_false
      host.enabled?.should be_false
    end
  end

  it "共有トークンが無ければ待ち受けず、取り直しもしない" do
    host = relay_host
    now = Time.instant

    host.start(relay_section(0, token: ""), now).should be_false
    host.tick(now + Frame::RelayHost::RETRY_INTERVAL)

    host.listening?.should be_false
  end

  it "無効なら待ち受けない" do
    host = relay_host

    host.start(relay_section(0, enabled: false)).should be_false

    host.enabled?.should be_false
    host.listening?.should be_false
  end

  it "名乗るかどうかは、待ち受けを止めずに変えられる" do
    advertised = [] of Int32
    host = relay_host(advertised)
    section = relay_section(0)
    section.advertise = false
    begin
      host.start(section)
      advertised.should be_empty
      server = host.server

      host.advertise = true

      host.server.should be server
      advertised.size.should eq 1
    ensure
      host.stop
    end
  end
end
