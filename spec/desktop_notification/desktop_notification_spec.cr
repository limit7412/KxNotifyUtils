require "../spec_helper"
require "../../src/desktop_notification/repository"
require "../../src/desktop_notification/usecase"

# バスの代わり。呼び出しを記録し、決めた返事を返す。
private class StubBus < DBus::Connection
  getter calls = [] of {String, Bytes}
  getter replies = [] of {UInt32, String, Bytes}
  getter errors = [] of {UInt32, String}
  # RequestName への返事。1 は名前を持てた、3 はほかの持ち主がいる。
  property name_reply : UInt32 = 1_u32
  getter? closed : Bool = false

  def unique_name : String
    ":1.9"
  end

  def call(
    destination : String, path : String, interface : String, member : String,
    signature : String = "", body : Bytes = Bytes.empty,
  ) : DBus::Message
    @calls << {member, body}
    values = member == "RequestName" ? [DBus::Value.new(@name_reply)] : [] of DBus::Value
    DBus::Message.new(DBus::Message::Type::MethodReturn, 1_u32, body: values)
  end

  def reply(to : DBus::Message, signature : String = "", body : Bytes = Bytes.empty) : Nil
    @replies << {to.serial, signature, body}
  end

  def reply_error(to : DBus::Message, name : String, text : String) : Nil
    @errors << {to.serial, name}
  end

  def next_message : DBus::Message
    raise IO::Error.new("closed")
  end

  def close : Nil
    @closed = true
  end
end

private def value(raw) : DBus::Value
  DBus::Value.new(raw)
end

private def notify_call(
  app = "Vesktop", summary = "件名", body = "本文", replaces = 0_u32, icon = "",
  hints = {} of String => DBus::Value, serial = 5_u32,
) : DBus::Message
  DBus::Message.new(
    DBus::Message::Type::MethodCall, serial, path: DesktopNotification::PATH,
    interface: DesktopNotification::INTERFACE, member: "Notify", sender: ":1.20", signature: "susssasa{sv}i",
    body: [
      value(app), value(replaces), value(icon), value(summary), value(body),
      value([] of DBus::Value), value(hints), value(-1),
    ])
end

private def signal(member : String, *arguments : String) : DBus::Message
  DBus::Message.new(
    DBus::Message::Type::Signal, 2_u32, path: DBus::BUS_PATH, interface: DBus::BUS_INTERFACE, member: member,
    body: arguments.map { |argument| value(argument) }.to_a)
end

private def listener_with(received : Array(DesktopNotification::Notification), serve = true) : DesktopNotification::Listener
  DesktopNotification::Listener.new(
    serve, -> { raise DBus::Error.new("spec ではつながない"); StubBus.new.as(DBus::Connection) }, "1.2.3",
    ->(notification : DesktopNotification::Notification) { received << notification; nil }, 10.milliseconds)
end

describe DesktopNotification::Parser do
  it "Notify の引数から、アプリ、件名、本文を読む" do
    parsed = DesktopNotification::Parser.parse(notify_call).not_nil!

    parsed.app_name.should eq "Vesktop"
    parsed.summary.should eq "件名"
    parsed.body.should eq "本文"
    parsed.replaces_id.should eq 0
    parsed.app_id.should eq "Vesktop"
    parsed.icon.should be_nil
  end

  it "desktop-entry があれば、それをアプリの識別子にする" do
    parsed = DesktopNotification::Parser.parse(notify_call(hints: {"desktop-entry" => value("dev.vencord.Vesktop")})).not_nil!

    parsed.app_id.should eq "dev.vencord.Vesktop"
    incoming = parsed.to_incoming
    incoming.source.should eq "desktop"
    incoming.app_id.should eq "dev.vencord.Vesktop"
    incoming.app_name.should eq "Vesktop"
  end

  it "アプリ名が空なら、desktop-entry を名前にも使う。どちらも無ければ unknown にする" do
    DesktopNotification::Parser.parse(notify_call(app: "", hints: {"desktop-entry" => value("firefox")})).not_nil!.display_name.should eq "firefox"
    DesktopNotification::Parser.parse(notify_call(app: "")).not_nil!.app_id.should eq "unknown"
  end

  it "本文の装飾のタグを外し、文字参照を戻す。タグでない不等号は残す" do
    parsed = DesktopNotification::Parser.parse(
      notify_call(body: "<b>太字</b> &amp; <a href=\"https://example.com\">リンク</a> 1 &lt; 2 <3")).not_nil!

    parsed.body.should eq "太字 & リンク 1 < 2 <3"
  end

  it "引数の形が違う呼び出しは読まない" do
    message = DBus::Message.new(
      DBus::Message::Type::MethodCall, 1_u32, interface: DesktopNotification::INTERFACE, member: "Notify",
      signature: "s", body: [value("x")])
    DesktopNotification::Parser.parse(message).should be_nil
  end

  it "画素で渡された画像を PNG にしてアイコンにする" do
    pixels = Bytes[255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255, 255, 255, 255, 128]
    image = value([value(2), value(2), value(8), value(true), value(8), value(4), value(pixels)])
    icon = DesktopNotification::Parser.parse(notify_call(hints: {"image-data" => image})).not_nil!.icon.not_nil!

    icon.base64?.should be_true
    Base64.decode(icon.value)[0, 8].should eq DesktopNotification::Png::SIGNATURE
  end

  {% unless flag?(:windows) %}
    it "PNG のファイルを指すアイコンを読む。PNG でないファイルと名前だけの指定は使わない" do
      directory = File.tempname("kx-desktop-icon")
      Dir.mkdir_p(directory)
      begin
        png = File.join(directory, "icon.png")
        File.write(png, DesktopNotification::Png.encode(1, 1, 3, 8, 3, Bytes[1, 2, 3]).not_nil!)
        text = File.join(directory, "icon.svg")
        File.write(text, "<svg/>")

        DesktopNotification::Parser.parse(notify_call(icon: png)).not_nil!.icon.not_nil!.base64?.should be_true
        DesktopNotification::Parser.parse(notify_call(icon: "file://#{png}")).not_nil!.icon.should_not be_nil
        DesktopNotification::Parser.parse(notify_call(hints: {"image-path" => value(png)})).not_nil!.icon.should_not be_nil
        DesktopNotification::Parser.parse(notify_call(icon: text)).not_nil!.icon.should be_nil
        DesktopNotification::Parser.parse(notify_call(icon: "dialog-information")).not_nil!.icon.should be_nil
      ensure
        FileUtils.rm_rf(directory)
      end
    end
  {% end %}
end

describe DesktopNotification::Png do
  it "RGB と RGBA の画素を PNG にする" do
    rgb = DesktopNotification::Png.encode(2, 1, 6, 8, 3, Bytes[1, 2, 3, 4, 5, 6]).not_nil!
    rgb[0, 8].should eq DesktopNotification::Png::SIGNATURE
    # IHDR の中身は 16 バイト目から。幅、高さ、ビット数、色の種類の順である。
    rgb[16, 10].should eq Bytes[0, 0, 0, 2, 0, 0, 0, 1, 8, 2]
    DesktopNotification::Png.encode(1, 1, 4, 8, 4, Bytes[1, 2, 3, 4]).not_nil![25].should eq 6
  end

  it "行の詰め物があっても、画素の分だけを使う" do
    padded = DesktopNotification::Png.encode(1, 2, 8, 8, 3, Bytes[1, 2, 3, 0, 0, 0, 0, 0, 4, 5, 6]).not_nil!
    tight = DesktopNotification::Png.encode(1, 2, 3, 8, 3, Bytes[1, 2, 3, 4, 5, 6]).not_nil!
    padded.should eq tight
  end

  it "扱えない形と、足りない画素、大きすぎる画像は断る" do
    DesktopNotification::Png.encode(1, 1, 3, 16, 3, Bytes[1, 2, 3]).should be_nil
    DesktopNotification::Png.encode(1, 1, 2, 8, 2, Bytes[1, 2]).should be_nil
    DesktopNotification::Png.encode(2, 2, 8, 8, 4, Bytes.new(8)).should be_nil
    DesktopNotification::Png.encode(2, 1, 4, 8, 4, Bytes.new(8)).should be_nil
    DesktopNotification::Png.encode(4096, 1, 16384, 8, 4, Bytes.new(16384)).should be_nil
  end
end

describe DesktopNotification::Listener do
  it "名前を持てたら、通知を受け取るサービスを務める" do
    received = [] of DesktopNotification::Notification
    listener = listener_with(received)
    bus = StubBus.new

    listener.claim(bus)
    listener.serving?.should be_true

    listener.handle_control(bus, notify_call(serial: 11_u32))
    received.map(&.summary).should eq ["件名"]
    bus.replies.size.should eq 1
    bus.replies[0][0].should eq 11
    bus.replies[0][1].should eq "u"
    listener.stop
  end

  it "置き換えの通知には、同じ番号を返す" do
    received = [] of DesktopNotification::Notification
    listener = listener_with(received)
    bus = StubBus.new
    listener.claim(bus)

    listener.handle_control(bus, notify_call)
    listener.handle_control(bus, notify_call(replaces: 77_u32))
    IO::ByteFormat::LittleEndian.decode(UInt32, bus.replies[0][2]).should eq 1
    IO::ByteFormat::LittleEndian.decode(UInt32, bus.replies[1][2]).should eq 77
    listener.stop
  end

  it "機能と版の問い合わせに答え、知らない呼び出しにはエラーを返す" do
    listener = listener_with([] of DesktopNotification::Notification)
    bus = StubBus.new
    listener.claim(bus)
    ask = ->(interface : String, member : String) do
      listener.handle_control(bus, DBus::Message.new(
        DBus::Message::Type::MethodCall, 1_u32, interface: interface, member: member, sender: ":1.20"))
    end

    ask.call(DesktopNotification::INTERFACE, "GetCapabilities")
    ask.call(DesktopNotification::INTERFACE, "GetServerInformation")
    ask.call(DesktopNotification::INTERFACE, "CloseNotification")
    ask.call(DesktopNotification::INTERFACE, "Unknown")
    bus.replies.map(&.[1]).should eq ["as", "ssss", ""]
    bus.errors.map(&.[1]).should eq ["org.freedesktop.DBus.Error.UnknownMethod"]
    listener.stop
  end

  it "ほかの持ち主がいれば、サービスは務めない" do
    listener = listener_with([] of DesktopNotification::Notification)
    bus = StubBus.new
    bus.name_reply = 3_u32

    listener.claim(bus)
    listener.serving?.should be_false
    listener.stop
  end

  it "名前を譲ったら務めるのをやめ、持ち主がいなくなったら持ち直す" do
    listener = listener_with([] of DesktopNotification::Notification)
    bus = StubBus.new
    listener.claim(bus)

    listener.handle_control(bus, signal("NameLost", DesktopNotification::BUS_NAME))
    listener.serving?.should be_false

    listener.handle_control(bus, signal("NameOwnerChanged", DesktopNotification::BUS_NAME, ":1.30", ""))
    listener.serving?.should be_true
    bus.calls.count { |call| call[0] == "RequestName" }.should eq 2

    listener.handle_control(bus, signal("NameOwnerChanged", DesktopNotification::BUS_NAME, ":1.9", ":1.31"))
    listener.serving?.should be_false
    # ほかの名前の変化は見ない。
    listener.handle_control(bus, signal("NameOwnerChanged", "org.example.Other", ":1.31", ""))
    listener.serving?.should be_false
    listener.stop
  end

  it "監視では、Notify の呼び出しだけを拾う" do
    received = [] of DesktopNotification::Notification
    listener = listener_with(received)

    listener.observe(notify_call(summary: "写し"))
    listener.observe(DBus::Message.new(
      DBus::Message::Type::MethodCall, 1_u32, interface: DesktopNotification::INTERFACE, member: "GetCapabilities"))
    listener.observe(signal("NameLost", DesktopNotification::BUS_NAME))
    received.map(&.summary).should eq ["写し"]
  end

  it "監視では、返事から新しい通知の番号を知る" do
    identified = [] of {String, UInt32}
    listener = DesktopNotification::Listener.new(
      false, -> { raise DBus::Error.new("spec ではつながない"); StubBus.new.as(DBus::Connection) }, "1.2.3",
      ->(_notification : DesktopNotification::Notification) { nil }, 10.milliseconds,
      on_identified: ->(notification : DesktopNotification::Notification, id : UInt32) { identified << {notification.summary, id}; nil })

    call = notify_call(summary: "新着", serial: 9_u32)
    listener.observe(call)
    reply = DBus::Message.new(
      DBus::Message::Type::MethodReturn, 2_u32, reply_serial: 9_u32, destination: call.sender, signature: "u",
      body: [value(31_u32)])
    listener.observe(reply)
    # 同じ返事がもう一度来ても、結び付ける相手はもういない。
    listener.observe(reply)

    identified.should eq [{"新着", 31_u32}]
  end
end

describe DesktopNotification::Repository do
  it "受け取った通知を溜め、まとめて返す" do
    repository = DesktopNotification::Repository.new(DesktopNotification::Settings.new, "1.2.3")
    repository.accept(DesktopNotification::Parser.parse(notify_call(summary: "1 件目")).not_nil!)
    repository.accept(DesktopNotification::Parser.parse(notify_call(summary: "2 件目")).not_nil!)

    repository.source_id.should eq "desktop"
    repository.poll_new.map(&.title).should eq ["1 件目", "2 件目"]
    repository.poll_new.should be_empty
  end

  it "内容の変わらない置き換えは捨て、変わった置き換えは通す" do
    repository = DesktopNotification::Repository.new(DesktopNotification::Settings.new, "1.2.3")
    accept = ->(summary : String, replaces : UInt32) do
      repository.accept(DesktopNotification::Parser.parse(notify_call(summary: summary, replaces: replaces)).not_nil!)
    end

    repository.identify(DesktopNotification::Parser.parse(notify_call(summary: "ダウンロード中")).not_nil!, 4_u32)
    accept.call("ダウンロード中", 0_u32)
    accept.call("ダウンロード中", 4_u32)
    accept.call("ダウンロード完了", 4_u32)
    accept.call("ダウンロード完了", 4_u32)
    # 新しい通知（置き換えでないもの）は、同じ文面でも通す。
    accept.call("ダウンロード完了", 0_u32)
    repository.poll_new.map(&.title).should eq ["ダウンロード中", "ダウンロード完了", "ダウンロード完了"]
  end

  it "置き換えは、同じ番号の通知の内容と比べる" do
    repository = DesktopNotification::Repository.new(DesktopNotification::Settings.new, "1.2.3")
    notification = ->(summary : String, replaces : UInt32) do
      DesktopNotification::Parser.parse(notify_call(summary: summary, replaces: replaces)).not_nil!
    end

    # 同じアプリが、通知 1 と通知 2 を並べて更新する。
    repository.accept(notification.call("処理中", 0_u32))
    repository.identify(notification.call("処理中", 0_u32), 1_u32)
    repository.accept(notification.call("完了", 0_u32))
    repository.identify(notification.call("完了", 0_u32), 2_u32)
    # 通知 1 の「完了」は、通知 2 と同じ文面でも、通知 1 にとっては変化である。
    repository.accept(notification.call("完了", 1_u32))
    repository.accept(notification.call("完了", 2_u32))

    repository.poll_new.map(&.title).should eq ["処理中", "完了", "完了"]
  end

  it "溜まりすぎた分は捨てる" do
    repository = DesktopNotification::Repository.new(DesktopNotification::Settings.new, "1.2.3")
    (DesktopNotification::Repository::QUEUE_LIMIT + 5).times do |index|
      repository.accept(DesktopNotification::Parser.parse(notify_call(summary: "通知 #{index}")).not_nil!)
    end

    repository.poll_new.size.should eq DesktopNotification::Repository::QUEUE_LIMIT
  end

  it "つながっていない間は、接続もサービスも無い扱いにする" do
    repository = DesktopNotification::Repository.new(DesktopNotification::Settings.new, "1.2.3")
    repository.connected?.should be_false
    repository.serving?.should be_false
  end
end

describe DesktopNotification::MessageBuilder do
  it "共通の整形で、アプリ名を前置きした件名にする" do
    builder = DesktopNotification::MessageBuilder.new(Fakes::Icons.new)
    incoming = DesktopNotification::Parser.parse(notify_call).not_nil!.to_incoming

    builder.source_id.should eq "desktop"
    builder.build(incoming, Config::Defaults.new.to_resolved).title.should eq "Vesktop: 件名"
  end
end
