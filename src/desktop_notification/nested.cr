require "log"
require "../dbus/connection"
require "./models"

module DesktopNotification
  # 入れ子のデスクトップが使うセッションバスを探す。
  #
  # XSOverlay は、VR の中へ出すデスクトップとして Plasma を入れ子で立ち上げる
  # （steamos-nested-desktop が dbus-run-session 越しに startplasma-wayland を起動する）。
  # dbus-run-session は専用のバスを作るので、その中のアプリ（ブラウザなど）の通知は、
  # ユーザーのセッションバス（$XDG_RUNTIME_DIR/bus）には流れない。
  #
  # 専用のバスのアドレスは起動のたびに変わり（/tmp/dbus-XXXXXXXXXX）、決まった場所には書かれない。
  # そこで、そのデスクトップのプロセスの環境変数から読む。
  module NestedBus
    # 入れ子のデスクトップで通知を受け取るプロセスの名前。
    SHELL_COMMAND = "plasmashell"
    # 入れ子のデスクトップが XDG_RUNTIME_DIR に使うディレクトリの名前（/run/user/1000/nested_plasma）。
    RUNTIME_DIRECTORY = "nested_plasma"

    # 読む環境変数の大きさの上限。
    MAX_ENVIRON_SIZE = 256 * 1024

    # 同じユーザーのプロセスから、入れ子のデスクトップのバスのソケットを集めて返す。
    #
    # 対象は、名前が plasmashell のプロセスと、XDG_RUNTIME_DIR が nested_plasma で終わるプロセスである。
    # exclude には、すでにつないでいるバスのソケットを渡す。
    # デスクトップモードの plasmashell はユーザーのセッションバスを使うので、渡さないと同じ通知を 2 回読む。
    def self.find(
      proc_root : String = "/proc", uid : UInt32 = DBus::SocketConnection.current_uid, exclude : String? = nil,
    ) : Array(String)
      found = [] of String
      owner = uid.to_s
      Dir.each_child(proc_root) do |entry|
        next unless entry.each_char.all?(&.ascii_number?)
        directory = "#{proc_root}/#{entry}"
        path = bus_of(directory, owner)
        next if path.nil? || found.includes?(path) || !File.exists?(path)
        # 書き方の違う同じソケット（リンク越しなど）も、同じバスとして除く。
        next if exclude && (path == exclude || (File.exists?(exclude) && File.same?(path, exclude)))
        found << path
      end
      found
    rescue File::Error
      # /proc を読めない環境では、入れ子のデスクトップは無いものとして扱う。
      [] of String
    end

    # プロセス 1 つが入れ子のデスクトップのものなら、そのバスのソケットを返す。
    #
    # プロセスは調べている間にも終わるので、読めなければ対象外にする。
    private def self.bus_of(directory : String, owner : String) : String?
      return nil unless File.info?(directory).try(&.owner_id) == owner

      environment = read_environment("#{directory}/environ")
      address = environment["DBUS_SESSION_BUS_ADDRESS"]?.presence
      return nil unless address

      runtime = environment["XDG_RUNTIME_DIR"]?.try(&.rstrip('/')) || ""
      nested = runtime.ends_with?("/#{RUNTIME_DIRECTORY}") || File.read("#{directory}/comm").strip == SHELL_COMMAND
      nested ? DBus::SocketConnection.path_from_address(address) : nil
    rescue IO::Error | File::Error
      nil
    end

    # /proc/<pid>/environ は、KEY=VALUE を NUL で区切って並べたものである。
    private def self.read_environment(path : String) : Hash(String, String)
      content = File.open(path) { |file| IO::Sized.new(file, MAX_ENVIRON_SIZE).gets_to_end }
      content.split('\0', remove_empty: true).to_h do |pair|
        key, _, value = pair.partition('=')
        {key, value}
      end
    end
  end

  # 入れ子のデスクトップのバスを、見つかった数だけ監視する。
  #
  # こちらのバスでは通知を受け取るサービスを務めない。入れ子のデスクトップには Plasma がいて、
  # 通知はそこへ表示される。読むのは写しだけである。
  #
  # デスクトップは立ち上げ直すとバスが変わる。決まった間隔で探し直し、
  # 新しいバスには監視を足し、無くなったバスの監視は止める。
  class NestedMonitors
    Log = ::Log.for("desktop_notification")

    # 探し直す間隔。デスクトップを開いてから通知を読めるようになるまでの、長いほうの待ち時間になる。
    RESCAN_INTERVAL = 15.seconds

    def initialize(
      @discover : -> Array(String),
      @open : String -> DBus::Connection,
      @version : String,
      # 引数は、通知と、それが流れたバスのソケットである。
      @on_notification : Notification, String -> Nil,
      @on_identified : Notification, UInt32, String -> Nil,
      @interval : Time::Span = RESCAN_INTERVAL,
    )
      @listeners = {} of String => Listener
      @stopped = true
    end

    # 監視しているバスのソケット。
    def paths : Array(String)
      @listeners.keys
    end

    def start : Nil
      return unless @stopped
      @stopped = false
      spawn(name: "desktop-notification-nested") do
        until @stopped
          refresh
          wait
        end
      end
    end

    def stop : Nil
      @stopped = true
      @listeners.each_value(&.stop)
      @listeners.clear
    end

    # バスを探し直し、監視を合わせる。
    def refresh : Nil
      found = @discover.call
      return if @stopped

      (@listeners.keys - found).each do |path|
        @listeners.delete(path).try(&.stop)
        Log.info { "入れ子のデスクトップのバスが無くなったため、監視を止めた: #{path}" }
      end
      (found - @listeners.keys).each do |path|
        @listeners[path] = watch(path)
        Log.info { "入れ子のデスクトップのバスを見つけたため、監視を始めた: #{path}" }
      end
    rescue exception
      Log.debug { "入れ子のデスクトップのバスを探せなかった: #{exception.message}" }
    end

    private def watch(path : String) : Listener
      listener = Listener.new(
        false, -> { @open.call(path) }, @version,
        ->(notification : Notification) { @on_notification.call(notification, path) },
        on_identified: ->(notification : Notification, id : UInt32) { @on_identified.call(notification, id, path) },
        bus_label: "入れ子のデスクトップのバス（#{path}）", warn_failures: false)
      listener.start
      listener
    end

    # 次に探すまで待つ。止められたら早く抜けられるよう、短く刻む。
    private def wait : Nil
      deadline = Time.instant + @interval
      until @stopped || Time.instant >= deadline
        sleep({0.5.seconds, @interval}.min)
      end
    end
  end
end
