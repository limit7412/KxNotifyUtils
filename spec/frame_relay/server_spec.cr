require "../spec_helper"
require "http/server"
require "http/web_socket"
require "../../src/frame_relay/server"

private TOKEN = "0123456789abcdef0123456789abcdef"

private def relay_wait(timeout = 3.seconds, &block : -> Bool) : Bool
  deadline = Time.instant + timeout
  until block.call
    return false if Time.instant > deadline
    sleep 5.milliseconds
  end
  true
end

# XSOverlay の代わりに立てる WebSocket サーバー。受けたテキストを記録する。
private class FakeXSOverlay
  getter received = Channel(String).new(8)
  getter sockets = [] of HTTP::WebSocket
  getter port : Int32

  def initialize
    handler = HTTP::WebSocketHandler.new do |socket, _context|
      @sockets << socket
      socket.on_message { |text| @received.send(text) }
    end
    @server = HTTP::Server.new([handler])
    @port = @server.bind_tcp("127.0.0.1", 0).port
    server = @server
    spawn { server.listen }
  end

  def close : Nil
    @server.close rescue nil
  end
end

private def upstream_for(port : Int32) : XSOverlay::WebsocketRepository
  settings = XSOverlay::Settings.new
  settings.host = "127.0.0.1"
  settings.websocket_port = port
  XSOverlay::WebsocketRepository.new(settings)
end

# 中継へつなぐ PC の代わり。受けたテキストを記録する。
private def connect(port : Int32, token : String? = TOKEN) : {HTTP::WebSocket, Channel(String)}
  query = token ? "?client=KxNotifyUtils&token=#{token}" : "?client=KxNotifyUtils"
  socket = HTTP::WebSocket.new(URI.parse("ws://127.0.0.1:#{port}/#{query}"))
  received = Channel(String).new(8)
  socket.on_message { |text| received.send(text) }
  spawn { socket.run rescue nil }
  {socket, received}
end

private def receive(channel : Channel(String), timeout = 3.seconds) : String?
  select
  when text = channel.receive
    text
  when timeout(timeout)
    nil
  end
end

private NOTIFICATION = %({"sender":"KxNotifyUtils","target":"xsoverlay","command":"SendNotification","jsonData":"{\\"title\\":\\"t\\"}"})

describe FrameRelay::Server do
  it "接続の直後に版を名乗る" do
    xsoverlay = FakeXSOverlay.new
    upstream = upstream_for(xsoverlay.port)
    server = FrameRelay::Server.new(upstream, TOKEN, 0, "1.2.3", "127.0.0.1")
    upstream.start
    relay_wait { upstream.connected? }.should be_true
    port = server.start

    _, received = connect(port)
    hello = FrameRelay::Hello.parse?(receive(received) || "")
    hello.try(&.version).should eq "1.2.3"
  ensure
    server.try(&.stop)
    upstream.try(&.stop)
    xsoverlay.try(&.close)
  end

  it "通知を XSOverlay へそのまま渡す" do
    xsoverlay = FakeXSOverlay.new
    upstream = upstream_for(xsoverlay.port)
    server = FrameRelay::Server.new(upstream, TOKEN, 0, "1.2.3", "127.0.0.1")
    upstream.start
    relay_wait { upstream.connected? }.should be_true
    port = server.start

    socket, _ = connect(port)
    socket.send(NOTIFICATION)

    receive(xsoverlay.received).should eq NOTIFICATION
    server.client_count.should eq 1
  ensure
    server.try(&.stop)
    upstream.try(&.stop)
    xsoverlay.try(&.close)
  end

  it "印を設定していれば、件名の頭へ足して渡す。直近の通知へは元の件名を渡す" do
    xsoverlay = FakeXSOverlay.new
    upstream = upstream_for(xsoverlay.port)
    server = FrameRelay::Server.new(upstream, TOKEN, 0, "1.2.3", "127.0.0.1")
    server.title_prefix = "PC: "
    forwarded = Channel(String).new(4)
    server.on_forwarded = ->(text : String) { forwarded.send(text); nil }
    upstream.start
    relay_wait { upstream.connected? }.should be_true
    port = server.start

    socket, _ = connect(port)
    socket.send(NOTIFICATION)

    original = FrameRelay::Filter.notification_title(NOTIFICATION).not_nil!
    FrameRelay::Filter.notification_title(receive(xsoverlay.received).not_nil!).should eq "PC: #{original}"
    FrameRelay::Filter.notification_title(receive(forwarded).not_nil!).should eq original

    # 動いている間に差し替えられる。空にすれば、受け取ったまま渡す。
    server.title_prefix = ""
    socket.send(NOTIFICATION)
    receive(xsoverlay.received).should eq NOTIFICATION
  ensure
    server.try(&.stop)
    upstream.try(&.stop)
    xsoverlay.try(&.close)
  end

  it "通知以外のコマンドは XSOverlay へ渡さない" do
    xsoverlay = FakeXSOverlay.new
    upstream = upstream_for(xsoverlay.port)
    server = FrameRelay::Server.new(upstream, TOKEN, 0, "1.2.3", "127.0.0.1")
    upstream.start
    relay_wait { upstream.connected? }.should be_true
    port = server.start

    socket, _ = connect(port)
    socket.send(%({"command":"SetOverlayOpacity","jsonData":"{}"}))
    socket.send(NOTIFICATION)

    # 後から送った通知だけが届く。先のコマンドが渡っていれば、そちらが先に届く。
    receive(xsoverlay.received).should eq NOTIFICATION
  ensure
    server.try(&.stop)
    upstream.try(&.stop)
    xsoverlay.try(&.close)
  end

  it "XSOverlay の応答を PC へ返す" do
    xsoverlay = FakeXSOverlay.new
    upstream = upstream_for(xsoverlay.port)
    server = FrameRelay::Server.new(upstream, TOKEN, 0, "1.2.3", "127.0.0.1")
    upstream.start
    relay_wait { upstream.connected? }.should be_true
    port = server.start

    _, received = connect(port)
    receive(received) # 挨拶
    relay_wait { !xsoverlay.sockets.empty? }.should be_true
    xsoverlay.sockets.first.send(%({"command":"PlatformInformation","jsonData":"{}"}))

    receive(received).should eq %({"command":"PlatformInformation","jsonData":"{}"})
  ensure
    server.try(&.stop)
    upstream.try(&.stop)
    xsoverlay.try(&.close)
  end

  it "トークンが違う接続と、トークンの無い接続を断る" do
    xsoverlay = FakeXSOverlay.new
    upstream = upstream_for(xsoverlay.port)
    server = FrameRelay::Server.new(upstream, TOKEN, 0, "1.2.3", "127.0.0.1")
    upstream.start
    relay_wait { upstream.connected? }.should be_true
    port = server.start

    expect_raises(Socket::Error) { connect(port, "wrongwrongwrongwrong") }
    expect_raises(Socket::Error) { connect(port, nil) }
    server.client_count.should eq 0
  ensure
    server.try(&.stop)
    upstream.try(&.stop)
    xsoverlay.try(&.close)
  end

  it "トークンを設定していない中継は、どの接続も断る" do
    xsoverlay = FakeXSOverlay.new
    upstream = upstream_for(xsoverlay.port)
    server = FrameRelay::Server.new(upstream, "", 0, "1.2.3", "127.0.0.1")
    upstream.start
    relay_wait { upstream.connected? }.should be_true
    port = server.start

    expect_raises(Socket::Error) { connect(port, "") }
    expect_raises(Socket::Error) { connect(port, nil) }
  ensure
    server.try(&.stop)
    upstream.try(&.stop)
    xsoverlay.try(&.close)
  end

  it "XSOverlay につながっていない間は接続を断る" do
    # 誰も待ち受けていないポートを XSOverlay の場所にする。
    upstream = upstream_for(1)
    server = FrameRelay::Server.new(upstream, TOKEN, 0, "1.2.3", "127.0.0.1")
    port = server.start

    expect_raises(Socket::Error) { connect(port) }
  ensure
    server.try(&.stop)
  end

  it "XSOverlay との接続が切れたら PC との接続を閉じる" do
    xsoverlay = FakeXSOverlay.new
    upstream = upstream_for(xsoverlay.port)
    server = FrameRelay::Server.new(upstream, TOKEN, 0, "1.2.3", "127.0.0.1")
    upstream.start
    relay_wait { upstream.connected? }.should be_true
    port = server.start

    socket, _ = connect(port)
    relay_wait { server.client_count == 1 }.should be_true
    relay_wait { !xsoverlay.sockets.empty? }.should be_true
    xsoverlay.sockets.first.close

    relay_wait { server.client_count == 0 }.should be_true
    relay_wait { socket.closed? }.should be_true
  ensure
    server.try(&.stop)
    upstream.try(&.stop)
    xsoverlay.try(&.close)
  end
end
