require "../spec_helper"
require "http/server"
require "socket"
require "../../src/xsoverlay/websocket_repository"
require "../../src/xsoverlay/udp_repository"

private def message(icon = Notify::Icon.builtin("default"))
  Notify::Message.new(
    title: "Discord: 件名",
    body: "本文",
    icon: icon,
    timeout: 6.5,
    sound: "default",
    volume: 0.7,
    source_app: "KxNotifyUtils",
  )
end

private def settings(websocket_port = 0, udp_port = 0, host = "localhost")
  XSOverlay::Settings.from_json(
    {"websocket_port" => websocket_port, "udp_port" => udp_port, "host" => host}.to_json)
end

# 接続が確立するまで待つ。実サーバ相手のため、時間ではなく状態の変化を待つ。
private def wait_until(timeout = 3.seconds, &block : -> Bool) : Bool
  deadline = Time.monotonic + timeout
  until block.call
    return false if Time.monotonic > deadline
    sleep 5.milliseconds
  end
  true
end

describe XSOverlay::WebsocketRepository do
  it "client クエリパラメータを付けた接続先を組み立てる" do
    XSOverlay::WebsocketRepository.new(settings(websocket_port: 42070)).endpoint
      .should eq "ws://localhost:42070/?client=KxNotifyUtils"
  end

  it "接続先のホストを設定から取る" do
    XSOverlay::WebsocketRepository.new(settings(websocket_port: 42070, host: "192.168.1.8")).endpoint
      .should eq "ws://192.168.1.8:42070/?client=KxNotifyUtils"
  end

  it "IPv6 のリテラルは角括弧で囲む" do
    XSOverlay::WebsocketRepository.new(settings(websocket_port: 42070, host: "::1")).endpoint
      .should eq "ws://[::1]:42070/?client=KxNotifyUtils"
  end

  it "未接続のうちは送信せず false を返す" do
    repository = XSOverlay::WebsocketRepository.new(settings(websocket_port: 1))

    repository.send_message(message).should be_false
  end

  it "接続先が受け取ったエンベロープに通知オブジェクトが入る" do
    received = Channel(String).new(1)
    queries = Channel(String).new(1)
    handler = HTTP::WebSocketHandler.new do |socket, context|
      queries.send(context.request.query || "")
      socket.on_message { |text| received.send(text) }
    end
    server = HTTP::Server.new([handler])
    address = server.bind_unused_port
    spawn { server.listen }

    repository = XSOverlay::WebsocketRepository.new(settings(websocket_port: address.port))
    repository.start
    wait_until { repository.connected? }.should be_true

    repository.send_message(message).should be_true
    envelope = JSON.parse(received.receive)
    envelope["command"].as_s.should eq "SendNotification"
    JSON.parse(envelope["jsonData"].as_s)["title"].as_s.should eq "Discord: 件名"
    queries.receive.should eq "client=KxNotifyUtils"
  ensure
    repository.try(&.stop)
    server.try(&.close)
  end

  it "接続が切れたら再接続して中継が復帰する" do
    connections = Channel(HTTP::WebSocket).new(4)
    received = Channel(String).new(4)
    handler = HTTP::WebSocketHandler.new do |socket, _context|
      connections.send(socket)
      socket.on_message { |text| received.send(text) }
    end
    server = HTTP::Server.new([handler])
    address = server.bind_unused_port
    spawn { server.listen }

    repository = XSOverlay::WebsocketRepository.new(settings(websocket_port: address.port))
    repository.start
    wait_until { repository.connected? }.should be_true

    connections.receive.close
    wait_until { !repository.connected? }.should be_true
    repository.send_message(message).should be_false

    wait_until(10.seconds) { repository.connected? }.should be_true
    repository.send_message(message).should be_true
    received.receive.should_not be_empty
  ensure
    repository.try(&.stop)
    server.try(&.close)
  end

  it "再接続を待つ間に止めて始め直しても、接続は 1 本だけである" do
    connected = Atomic(Int32).new(0)
    handler = HTTP::WebSocketHandler.new { |_socket, _context| connected.add(1) }
    server = HTTP::Server.new([handler])
    address = server.bind_unused_port
    spawn { server.listen }

    # まず、開いていないポートへ向けて始め、再接続の待ちに入らせる。
    closed = TCPServer.new("127.0.0.1", 0)
    closed_port = closed.local_address.port
    closed.close
    repository = XSOverlay::WebsocketRepository.new(settings(websocket_port: closed_port, host: "127.0.0.1"))
    repository.start
    sleep 100.milliseconds

    repository.stop
    repository.settings = settings(websocket_port: address.port, host: "127.0.0.1")
    repository.start
    wait_until { repository.connected? }.should be_true

    # 古いファイバが残っていれば、待ちが明けたところで 2 本目をつなぐ。
    sleep XSOverlay::WebsocketRepository::BACKOFF_MIN + 300.milliseconds
    connected.get.should eq 1
    repository.connected?.should be_true
  ensure
    repository.try(&.stop)
    server.try(&.close)
  end
end

describe XSOverlay::UdpRepository do
  it "通知オブジェクトをエンベロープに包まずそのまま送る" do
    listener = UDPSocket.new
    listener.bind "127.0.0.1", 0
    port = listener.local_address.port

    repository = XSOverlay::UdpRepository.new(settings(udp_port: port))
    repository.start
    repository.send_message(message).should be_true

    payload, _ = listener.receive
    json = JSON.parse(payload)
    json["title"].as_s.should eq "Discord: 件名"
    json["audioPath"].as_s.should eq "default"
    # XSOverlay は messageType が 1 でない UDP の通知を無視する。
    json["messageType"].as_i.should eq 1
    json["type"]?.should be_nil
  ensure
    repository.try(&.stop)
    listener.try(&.close)
  end

  it "開けていなければ送信のときに開き直す" do
    listener = UDPSocket.new
    listener.bind "127.0.0.1", 0
    port = listener.local_address.port

    # start を呼ばず、開始に失敗したまま置かれた状態を作る。
    repository = XSOverlay::UdpRepository.new(settings(udp_port: port))
    repository.send_message(message).should be_true

    payload, _ = listener.receive
    payload.should_not be_empty
  ensure
    repository.try(&.stop)
    listener.try(&.close)
  end
  it "ホストを名前で指定しても IPv4 で届く" do
    listener = UDPSocket.new
    listener.bind "127.0.0.1", 0
    port = listener.local_address.port

    repository = XSOverlay::UdpRepository.new(settings(udp_port: port, host: "localhost"))
    repository.send_message(message).should be_true

    payload, _ = listener.receive
    payload.should_not be_empty
  ensure
    repository.try(&.stop)
    listener.try(&.close)
  end

  it "自分のマシン宛てでは 1 つのデータグラムに収まる大きさのアイコンを残す" do
    listener = UDPSocket.new
    listener.bind "127.0.0.1", 0
    port = listener.local_address.port

    repository = XSOverlay::UdpRepository.new(settings(udp_port: port, host: "127.0.0.1"))
    repository.send_message(message(Notify::Icon.base64("A" * 4000))).should be_true

    buffer = Bytes.new(65_536)
    size, _ = listener.receive(buffer)
    json = JSON.parse(String.new(buffer[0, size]))
    json["useBase64Icon"].as_bool.should be_true
    json["icon"].as_s.size.should eq 4000
  ensure
    repository.try(&.stop)
    listener.try(&.close)
  end

  it "1 つのデータグラムに収まらないアイコンは既定のアイコンへ差し替えて送る" do
    listener = UDPSocket.new
    listener.bind "127.0.0.1", 0
    port = listener.local_address.port

    repository = XSOverlay::UdpRepository.new(settings(udp_port: port, host: "127.0.0.1"))
    repository.send_message(message(Notify::Icon.base64("A" * 70_000))).should be_true

    payload, _ = listener.receive
    json = JSON.parse(payload)
    json["useBase64Icon"].as_bool.should be_false
    json["icon"].as_s.should eq "default"
  ensure
    repository.try(&.stop)
    listener.try(&.close)
  end

  it "名前を引けなかった直後は、引き直さずに false を返す" do
    repository = XSOverlay::UdpRepository.new(settings(udp_port: 42069, host: "no-such-host.invalid"))

    repository.send_message(message).should be_false
    started = Time.instant
    repository.send_message(message).should be_false
    (Time.instant - started).should be < 100.milliseconds
  ensure
    repository.try(&.stop)
  end
end
