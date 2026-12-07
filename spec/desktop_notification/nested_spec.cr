require "file_utils"
require "../spec_helper"
require "../../src/desktop_notification/repository"

# 入れ子のデスクトップのバスの代わり。渡されたメッセージを順に返し、閉じられたら接続が切れた扱いにする。
private class NestedStubBus < DBus::Connection
  getter calls = [] of String
  getter? closed : Bool = false

  def initialize
    @messages = Channel(DBus::Message).new(8)
  end

  def deliver(message : DBus::Message) : Nil
    @messages.send(message)
  end

  def unique_name : String
    ":1.30"
  end

  def call(
    destination : String, path : String, interface : String, member : String,
    signature : String = "", body : Bytes = Bytes.empty,
  ) : DBus::Message
    @calls << member
    DBus::Message.new(DBus::Message::Type::MethodReturn, 1_u32, body: [] of DBus::Value)
  end

  def reply(to : DBus::Message, signature : String = "", body : Bytes = Bytes.empty) : Nil
  end

  def reply_error(to : DBus::Message, name : String, text : String) : Nil
  end

  def next_message : DBus::Message
    @messages.receive? || raise IO::Error.new("closed")
  end

  def close : Nil
    @closed = true
    @messages.close
  end
end

private def nested_notify_call(summary : String, replaces = 0_u32, serial = 5_u32) : DBus::Message
  DBus::Message.new(
    DBus::Message::Type::MethodCall, serial, path: DesktopNotification::PATH,
    interface: DesktopNotification::INTERFACE, member: "Notify", sender: ":1.20", signature: "susssasa{sv}i",
    body: [
      DBus::Value.new("Google Chrome"), DBus::Value.new(replaces), DBus::Value.new(""), DBus::Value.new(summary),
      DBus::Value.new("本文"), DBus::Value.new([] of DBus::Value), DBus::Value.new({} of String => DBus::Value),
      DBus::Value.new(-1),
    ])
end

private def nested_notification(summary : String, replaces = 0_u32) : DesktopNotification::Notification
  DesktopNotification::Parser.parse(nested_notify_call(summary, replaces)).not_nil!
end

# /proc の代わりのディレクトリへ、プロセス 1 つ分の comm と environ を置く。
private def nested_process(root : String, pid : Int32, command : String, environment : Hash(String, String)?) : Nil
  directory = File.join(root, pid.to_s)
  Dir.mkdir_p(directory)
  File.write(File.join(directory, "comm"), "#{command}\n")
  return unless environment
  File.write(File.join(directory, "environ"), environment.map { |key, value| "#{key}=#{value}\0" }.join)
end

private def nested_with_tempdir(&)
  root = File.tempname("kxnotifyutils-nested")
  Dir.mkdir_p(root)
  begin
    yield root
  ensure
    FileUtils.rm_rf(root)
  end
end

# 条件が成り立つまで、ほかのファイバーへ順番を譲りながら待つ。
private def nested_wait_until(&) : Nil
  deadline = Time.instant + 2.seconds
  until yield
    raise "待っても条件が成り立たなかった" if Time.instant >= deadline
    sleep 5.milliseconds
  end
end

describe DesktopNotification::NestedBus do
  it "plasmashell と、XDG_RUNTIME_DIR が nested_plasma のプロセスから、バスのソケットを読む" do
    nested_with_tempdir do |root|
      uid = File.info(root).owner_id.to_u32
      first = File.join(root, "dbus-first")
      second = File.join(root, "dbus-second")
      File.touch(first)
      File.touch(second)
      proc_root = File.join(root, "proc")
      nested_process(proc_root, 100, "plasmashell", {"DBUS_SESSION_BUS_ADDRESS" => "unix:path=#{first},guid=abc"})
      nested_process(proc_root, 101, "chrome", {
        "XDG_RUNTIME_DIR"          => "/run/user/1000/nested_plasma",
        "DBUS_SESSION_BUS_ADDRESS" => "unix:path=#{second}",
      })

      DesktopNotification::NestedBus.find(proc_root, uid).sort.should eq [first, second].sort
    end
  end

  it "入れ子のデスクトップでないプロセスと、数字でない項目は見ない" do
    nested_with_tempdir do |root|
      uid = File.info(root).owner_id.to_u32
      socket = File.join(root, "dbus-main")
      File.touch(socket)
      proc_root = File.join(root, "proc")
      nested_process(proc_root, 200, "steam", {
        "XDG_RUNTIME_DIR" => "/run/user/1000", "DBUS_SESSION_BUS_ADDRESS" => "unix:path=#{socket}",
      })
      nested_process(File.join(proc_root, "self"), 0, "plasmashell", {"DBUS_SESSION_BUS_ADDRESS" => "unix:path=#{socket}"})
      File.write(File.join(proc_root, "uptime"), "1.0")

      DesktopNotification::NestedBus.find(proc_root, uid).should be_empty
    end
  end

  it "同じバスは 1 つにまとめ、つないでいるバスと、ソケットの無いバスは除く" do
    nested_with_tempdir do |root|
      uid = File.info(root).owner_id.to_u32
      nested = File.join(root, "dbus-nested")
      session = File.join(root, "bus")
      File.touch(nested)
      File.touch(session)
      proc_root = File.join(root, "proc")
      nested_process(proc_root, 300, "plasmashell", {"DBUS_SESSION_BUS_ADDRESS" => "unix:path=#{nested}"})
      nested_process(proc_root, 301, "kwin_wayland", {
        "XDG_RUNTIME_DIR" => "/run/user/1000/nested_plasma/", "DBUS_SESSION_BUS_ADDRESS" => "unix:path=#{nested}",
      })
      # デスクトップモードの plasmashell は、ユーザーのセッションバスを使う。
      nested_process(proc_root, 302, "plasmashell", {"DBUS_SESSION_BUS_ADDRESS" => "unix:path=#{session}"})
      nested_process(proc_root, 303, "plasmashell", {"DBUS_SESSION_BUS_ADDRESS" => "unix:path=#{root}/gone"})

      DesktopNotification::NestedBus.find(proc_root, uid, exclude: session).should eq [nested]
    end
  end

  it "環境変数を読めないプロセス、バスの無いプロセス、ほかのユーザーのプロセスは飛ばす" do
    nested_with_tempdir do |root|
      uid = File.info(root).owner_id.to_u32
      socket = File.join(root, "dbus-nested")
      File.touch(socket)
      proc_root = File.join(root, "proc")
      nested_process(proc_root, 400, "plasmashell", nil)
      nested_process(proc_root, 401, "plasmashell", {"XDG_RUNTIME_DIR" => "/run/user/1000/nested_plasma"})
      nested_process(proc_root, 402, "plasmashell", {"DBUS_SESSION_BUS_ADDRESS" => "tcp:host=localhost,port=1"})
      nested_process(proc_root, 403, "plasmashell", {"DBUS_SESSION_BUS_ADDRESS" => "unix:path=#{socket}"})

      DesktopNotification::NestedBus.find(proc_root, uid).should eq [socket]
      DesktopNotification::NestedBus.find(proc_root, uid + 1).should be_empty
      DesktopNotification::NestedBus.find(File.join(root, "missing"), uid).should be_empty
    end
  end
end

describe DesktopNotification::NestedMonitors do
  it "見つけたバスを監視し、通知をバスのソケットと合わせて渡す" do
    bus = NestedStubBus.new
    received = [] of {String, String}
    identified = [] of {UInt32, String}
    monitors = DesktopNotification::NestedMonitors.new(
      -> { ["/tmp/dbus-a"] }, ->(_path : String) { bus.as(DBus::Connection) }, "1.2.3",
      ->(notification : DesktopNotification::Notification, path : String) { received << {notification.summary, path}; nil },
      ->(_notification : DesktopNotification::Notification, id : UInt32, path : String) { identified << {id, path}; nil },
      10.milliseconds)

    monitors.start
    bus.deliver(nested_notify_call("入れ子の通知"))
    bus.deliver(DBus::Message.new(
      DBus::Message::Type::MethodReturn, 9_u32, reply_serial: 5_u32, destination: ":1.20",
      body: [DBus::Value.new(7_u32)]))
    nested_wait_until { !identified.empty? }
    monitors.stop

    # 入れ子のデスクトップでは Plasma が通知を表示する。名前は取りに行かず、監視だけをする。
    bus.calls.should eq ["BecomeMonitor"]
    received.should eq [{"入れ子の通知", "/tmp/dbus-a"}]
    identified.should eq [{7_u32, "/tmp/dbus-a"}]
    bus.closed?.should be_true
    monitors.paths.should be_empty
  end

  it "探し直して、新しいバスには監視を足し、無くなったバスの監視は止める" do
    found = ["/tmp/dbus-a"]
    buses = {} of String => NestedStubBus
    monitors = DesktopNotification::NestedMonitors.new(
      -> { found }, ->(path : String) { (buses[path] = NestedStubBus.new).as(DBus::Connection) }, "1.2.3",
      ->(_notification : DesktopNotification::Notification, _path : String) { nil },
      ->(_notification : DesktopNotification::Notification, _id : UInt32, _path : String) { nil },
      10.milliseconds)

    monitors.start
    nested_wait_until { buses.has_key?("/tmp/dbus-a") }
    monitors.paths.should eq ["/tmp/dbus-a"]

    # デスクトップを立ち上げ直すと、バスのソケットが変わる。
    found = ["/tmp/dbus-b"]
    nested_wait_until { buses.has_key?("/tmp/dbus-b") }
    monitors.paths.should eq ["/tmp/dbus-b"]
    buses["/tmp/dbus-a"].closed?.should be_true
    buses["/tmp/dbus-b"].closed?.should be_false

    found = [] of String
    nested_wait_until { monitors.paths.empty? }
    buses["/tmp/dbus-b"].closed?.should be_true
    monitors.stop
  end

  it "同じバスが続けて見つかっても、監視を増やさない" do
    opened = 0
    monitors = DesktopNotification::NestedMonitors.new(
      -> { ["/tmp/dbus-a"] }, ->(_path : String) { opened += 1; NestedStubBus.new.as(DBus::Connection) }, "1.2.3",
      ->(_notification : DesktopNotification::Notification, _path : String) { nil },
      ->(_notification : DesktopNotification::Notification, _id : UInt32, _path : String) { nil },
      10.milliseconds)

    monitors.start
    nested_wait_until { opened == 1 }
    sleep 50.milliseconds
    monitors.stop

    opened.should eq 1
  end
end

describe DesktopNotification::Repository do
  it "入れ子のデスクトップのバスに流れた通知も溜める" do
    bus = NestedStubBus.new
    repository = DesktopNotification::Repository.new(
      DesktopNotification::Settings.from_json(%({"serve": false})), "1.2.3",
      connect: -> { raise DBus::Error.new("spec ではつながない"); bus.as(DBus::Connection) },
      discover: -> { ["/tmp/dbus-a"] }, open: ->(_path : String) { bus.as(DBus::Connection) },
      rescan_interval: 10.milliseconds)

    repository.start
    bus.deliver(nested_notify_call("入れ子の通知"))
    titles = [] of String
    nested_wait_until { titles.concat(repository.poll_new.map(&.title)); !titles.empty? }
    repository.nested_paths.should eq ["/tmp/dbus-a"]
    repository.stop

    titles.should eq ["入れ子の通知"]
    repository.nested_paths.should be_empty
    bus.closed?.should be_true
  end

  it "nested が false なら、入れ子のデスクトップのバスは探さない" do
    searched = false
    repository = DesktopNotification::Repository.new(
      DesktopNotification::Settings.from_json(%({"serve": false, "nested": false})), "1.2.3",
      connect: -> { raise DBus::Error.new("spec ではつながない"); NestedStubBus.new.as(DBus::Connection) },
      discover: -> { searched = true; [] of String }, rescan_interval: 10.milliseconds)

    repository.start
    sleep 30.milliseconds
    repository.stop

    searched.should be_false
  end

  it "置き換えは、同じバスの同じ番号の通知と比べる" do
    repository = DesktopNotification::Repository.new(DesktopNotification::Settings.new, "1.2.3")

    # 通知の番号はバスごとに振られる。別のバスの通知 1 と文面が同じでも、置き換えは通す。
    repository.identify(nested_notification("完了"), 1_u32)
    repository.identify(nested_notification("処理中"), 1_u32, "/tmp/dbus-a")
    repository.accept(nested_notification("完了", 1_u32), "/tmp/dbus-a")
    repository.accept(nested_notification("完了", 1_u32), "/tmp/dbus-a")
    repository.accept(nested_notification("完了", 1_u32))

    repository.poll_new.map(&.title).should eq ["完了"]
  end
end
