require "../spec_helper"
require "../../src/dbus/connection"

private def notify_body : Bytes
  writer = DBus::Writer.new
  writer.string("Vesktop")
  writer.uint32(7_u32)
  writer.string("")
  writer.string("件名")
  writer.string("本文")
  writer.strings(["default", "開く"])
  writer.array(8) do
    writer.align(8)
    writer.string("desktop-entry")
    writer.signature("s")
    writer.string("vesktop")
    writer.align(8)
    writer.string("urgency")
    writer.signature("y")
    writer.byte(1_u8)
  end
  writer.int32(-1)
  writer.to_slice
end

describe DBus::Message do
  it "組み立てたメッセージを読み戻せる" do
    bytes = DBus::Message.encode(
      DBus::Message::Type::MethodCall, 42_u32, path: "/org/freedesktop/Notifications",
      interface: "org.freedesktop.Notifications", member: "Notify", destination: "org.freedesktop.Notifications",
      signature: "susssasa{sv}i", body: notify_body)
    (bytes.size - notify_body.size).should eq((bytes.size - notify_body.size) // 8 * 8)

    message = DBus::Message.read(IO::Memory.new(bytes))
    message.type.method_call?.should be_true
    message.serial.should eq 42
    message.path.should eq "/org/freedesktop/Notifications"
    message.interface.should eq "org.freedesktop.Notifications"
    message.member.should eq "Notify"
    message.signature.should eq "susssasa{sv}i"
    message.body.size.should eq 8
    message.body[0].as_s?.should eq "Vesktop"
    message.body[1].as_i?.should eq 7
    message.body[3].as_s?.should eq "件名"
    message.body[5].as_a?.try(&.map(&.as_s?)).should eq ["default", "開く"]
    hints = message.body[6].as_h?.not_nil!
    hints["desktop-entry"].as_s?.should eq "vesktop"
    hints["urgency"].as_i?.should eq 1
    message.body[7].as_i?.should eq -1
  end

  it "返事とエラーの宛先と、どの呼び出しへの返事かを載せる" do
    bytes = DBus::Message.encode(
      DBus::Message::Type::Error, 3_u32, error_name: "org.freedesktop.DBus.Error.UnknownMethod",
      reply_serial: 9_u32, destination: ":1.5")
    message = DBus::Message.read(IO::Memory.new(bytes))

    message.type.error?.should be_true
    message.error_name.should eq "org.freedesktop.DBus.Error.UnknownMethod"
    message.reply_serial.should eq 9
    message.destination.should eq ":1.5"
    message.body.should be_empty
  end

  it "ビッグエンディアンのメッセージも読む" do
    io = IO::Memory.new
    io.write_byte('B'.ord.to_u8)
    io.write_byte(4_u8)
    io.write_byte(0_u8)
    io.write_byte(1_u8)
    io.write_bytes(4_u32, IO::ByteFormat::BigEndian)
    io.write_bytes(5_u32, IO::ByteFormat::BigEndian)
    # ヘッダの項目は、シグネチャ（8 番、g）の 1 つだけで 7 バイト。8 の倍数まで 1 バイト詰める。
    io.write_bytes(7_u32, IO::ByteFormat::BigEndian)
    io.write(Bytes[8, 1, 'g'.ord, 0, 1, 'u'.ord, 0])
    io.write(Bytes[0])
    io.write_bytes(0x01020304_u32, IO::ByteFormat::BigEndian)
    io.rewind

    message = DBus::Message.read(io)
    message.type.signal?.should be_true
    message.serial.should eq 5
    message.body[0].as_i?.should eq 0x01020304
  end

  it "バイトの配列は Bytes で、構造体は並びで返す" do
    writer = DBus::Writer.new
    writer.align(8)
    writer.int32(2)
    writer.int32(1)
    writer.array(1) { 3.times { |index| writer.byte(index.to_u8) } }
    bytes = DBus::Message.encode(DBus::Message::Type::Signal, 1_u32, signature: "(iiay)", body: writer.to_slice)

    fields = DBus::Message.read(IO::Memory.new(bytes)).body[0].as_a?.not_nil!
    fields[0].as_i?.should eq 2
    fields[2].as_bytes?.should eq Bytes[0, 1, 2]
  end

  it "途中で切れたメッセージと、大きすぎるメッセージは断る" do
    bytes = DBus::Message.encode(DBus::Message::Type::Signal, 1_u32, signature: "s", body: Bytes[200, 0, 0, 0, 65, 0])
    expect_raises(DBus::Error) { DBus::Message.read(IO::Memory.new(bytes)) }

    huge = Bytes[108, 4, 0, 1, 0xff, 0xff, 0xff, 0x7f, 1, 0, 0, 0, 0, 0, 0, 0]
    expect_raises(DBus::Error, "大きすぎる") { DBus::Message.read(IO::Memory.new(huge)) }
  end

  it "入れ子の深すぎるシグネチャは断る" do
    expect_raises(DBus::Error) { DBus.skip_type("a" * 100 + "i", 0) }
  end
end

describe DBus::SocketConnection do
  it "セッションバスの場所を環境変数から決める" do
    DBus::SocketConnection.session_bus_path({"DBUS_SESSION_BUS_ADDRESS" => "unix:path=/run/user/1000/bus"}).should eq "/run/user/1000/bus"
    DBus::SocketConnection.session_bus_path({"DBUS_SESSION_BUS_ADDRESS" => "unix:path=/tmp/dbus%2Dx,guid=abc"}).should eq "/tmp/dbus-x"
    DBus::SocketConnection.session_bus_path({"XDG_RUNTIME_DIR" => "/run/user/1000"}).should eq "/run/user/1000/bus"
    DBus::SocketConnection.session_bus_path({"DBUS_SESSION_BUS_ADDRESS" => "tcp:host=localhost,port=1"}).should be_nil
    DBus::SocketConnection.session_bus_path({} of String => String).should be_nil
  end

  it "アドレスからソケットのパスを取り出す" do
    DBus::SocketConnection.path_from_address("unix:path=/tmp/dbus-k5l2PxjSvA,guid=0123").should eq "/tmp/dbus-k5l2PxjSvA"
    DBus::SocketConnection.path_from_address("tcp:host=localhost,port=1;unix:path=/tmp/dbus-x").should eq "/tmp/dbus-x"
    DBus::SocketConnection.path_from_address("unix:abstract=/tmp/dbus-x").should be_nil
  end

  {% unless flag?(:windows) %}
    it "認証と Hello を済ませ、呼び出しの返事を待つ間に届いたシグナルを取っておく" do
      left, right = UNIXSocket.pair
      done = Channel(String).new
      spawn do
        # バスの代わり。認証を受け、Hello に名前を返し、次の呼び出しにはシグナルを挟んでから返事をする。
        right.read_byte
        line = right.gets("\r\n", chomp: true) || ""
        right << "OK 1234\r\n"
        right.flush
        right.gets("\r\n", chomp: true)
        hello = DBus::Message.read(right)
        name = DBus::Writer.new
        name.string(":1.7")
        right.write(DBus::Message.encode(DBus::Message::Type::MethodReturn, 1_u32, reply_serial: hello.serial, signature: "s", body: name.to_slice))
        call = DBus::Message.read(right)
        right.write(DBus::Message.encode(DBus::Message::Type::Signal, 2_u32, path: "/x", interface: "x.Y", member: "Changed"))
        right.write(DBus::Message.encode(DBus::Message::Type::MethodReturn, 3_u32, reply_serial: call.serial))
        right.flush
        done.send(line)
      end

      connection = DBus::SocketConnection.new(left)
      connection.authenticate(1000_u32)
      connection.hello
      connection.unique_name.should eq ":1.7"
      connection.call("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "AddMatch").type.method_return?.should be_true
      connection.next_message.member.should eq "Changed"
      done.receive.should eq "AUTH EXTERNAL 31303030"
      connection.close
      right.close
    end
  {% end %}
end
