require "log"
require "../dbus/connection"
require "../notify/repository"
require "./models"
require "./nested"

module DesktopNotification
  # セッションバスから通知を受け取る。
  #
  # 受け取り方は 2 つあり、通知を受け取るサービス（org.freedesktop.Notifications の持ち主）がいるかで決まる。
  #
  # - **いるとき**（デスクトップモードの Plasma など）は、バスの監視の接続（BecomeMonitor）で Notify の呼び出しを読む。
  #   通知はそのサービスがこれまでどおり表示し、こちらは写しを受け取るだけである。
  # - **いないとき**（ゲームモード）は、自分がその名前を持って Notify を受ける。
  #   持ち主がいないと、アプリは通知を送る前に機能の問い合わせで諦めることがある。
  #
  # 名前は、ほかのサービスが取りに来たら譲る設定（ALLOW_REPLACEMENT）で持つ。
  # 譲ったあとは監視へ移り、そのサービスがいなくなれば持ち直す。
  #
  # 監視の接続からは何も送れない決まりなので、名前のやり取りには別の接続を使う。
  class Listener
    Log = ::Log.for("desktop_notification")

    # RequestName の指定。ほかのサービスへ譲り、取れなければ待たずに戻る。
    NAME_FLAG_ALLOW_REPLACEMENT = 1_u32
    NAME_FLAG_DO_NOT_QUEUE      = 4_u32
    # RequestName の返事のうち、名前を持てたことを表すもの。
    NAME_REPLY_PRIMARY_OWNER = 1
    NAME_REPLY_ALREADY_OWNER = 4

    OWNER_CHANGED_RULE = "type='signal',sender='org.freedesktop.DBus',interface='org.freedesktop.DBus'," \
                         "member='NameOwnerChanged',arg0='#{BUS_NAME}'"
    # 監視で受け取るもの。Notify の呼び出しと、通知サービスからの返事である。
    # 返事には新しい通知の番号が入っている。返事にはインターフェースもメンバーも付かないので、送り主で絞る。
    MONITOR_RULES = [
      "type='method_call',interface='#{INTERFACE}',member='Notify'",
      "type='method_return',sender='#{BUS_NAME}'",
      "type='error',sender='#{BUS_NAME}'",
    ]

    # つなぎ直すまでの待ち時間。
    RETRY_WAIT = 30.seconds

    INTROSPECTION = <<-XML
      <!DOCTYPE node PUBLIC "-//freedesktop//DTD D-BUS Object Introspection 1.0//EN" "http://www.freedesktop.org/standards/dbus/1.0/introspect.dtd">
      <node>
        <interface name="org.freedesktop.Notifications">
          <method name="GetCapabilities"><arg direction="out" type="as"/></method>
          <method name="Notify">
            <arg direction="in" type="s"/><arg direction="in" type="u"/><arg direction="in" type="s"/>
            <arg direction="in" type="s"/><arg direction="in" type="s"/><arg direction="in" type="as"/>
            <arg direction="in" type="a{sv}"/><arg direction="in" type="i"/><arg direction="out" type="u"/>
          </method>
          <method name="CloseNotification"><arg direction="in" type="u"/></method>
          <method name="GetServerInformation">
            <arg direction="out" type="s"/><arg direction="out" type="s"/><arg direction="out" type="s"/><arg direction="out" type="s"/>
          </method>
        </interface>
      </node>
      XML

    # いま通知を受け取るサービスを務めているか。
    getter? serving : Bool = false

    # 返事を待つ呼び出しを覚えておく件数の上限。返事の来ない呼び出しでメモリを使い続けない。
    PENDING_LIMIT = 32

    def initialize(
      @serve : Bool,
      @connect : -> DBus::Connection,
      @version : String,
      @on_notification : Notification -> Nil,
      @retry_wait : Time::Span = RETRY_WAIT,
      # 新しい通知に付いた番号が分かったときに呼ぶ。置き換えを見分けるために使う。
      @on_identified : Proc(Notification, UInt32, Nil)? = nil,
      # ログでバスを呼ぶ名前。ユーザーのセッションバスのほかに、入れ子のデスクトップのバスも読む。
      @bus_label : String = "セッションバス",
      # 読めなくなったことを warn で残すか。
      # 入れ子のデスクトップのバスは、デスクトップを閉じるたびに無くなる。異常ではないので info にする。
      @warn_failures : Bool = true,
    )
      # 監視で見た Notify の呼び出しのうち、返事（付いた番号）を待っているもの。
      @pending = {} of {String, UInt32} => Notification
      @stopped = false
      @control = nil.as(DBus::Connection?)
      @monitor = nil.as(DBus::Connection?)
      # 監視を始めるたびに進む番号。古い監視のファイバーが、止められたことを知るのに使う。
      @monitor_generation = 0
      @monitor_running = false
      @next_id = 0_u32
      @failure_logged = false
    end

    # バスへつながっているか。
    def connected? : Bool
      !@control.nil? || !@monitor.nil?
    end

    def start : Nil
      @stopped = false
      if @serve
        spawn(name: "desktop-notification-control") { run_control }
      else
        start_monitor
      end
    end

    def stop : Nil
      @stopped = true
      stop_monitor
      @control.try(&.close)
      @control = nil
      @serving = false
    end

    # 名前のやり取りをする接続を保ち、切れたらつなぎ直す。
    private def run_control : Nil
      until @stopped
        begin
          connection = @connect.call
          @control = connection
          @failure_logged = false
          writer = DBus::Writer.new
          writer.string(OWNER_CHANGED_RULE)
          connection.call(DBus::BUS_NAME, DBus::BUS_PATH, DBus::BUS_INTERFACE, "AddMatch", "s", writer.to_slice)
          claim(connection)
          until @stopped
            handle_control(connection, connection.next_message)
          end
        rescue exception
          log_failure(exception) unless @stopped
        ensure
          connection.try(&.close)
          @control = nil
          @serving = false
          stop_monitor
        end
        wait_retry
      end
    end

    # 名前を取りに行く。取れたら監視を止め、取れなければ監視で読む。
    def claim(connection : DBus::Connection) : Nil
      writer = DBus::Writer.new
      writer.string(BUS_NAME)
      writer.uint32(NAME_FLAG_ALLOW_REPLACEMENT | NAME_FLAG_DO_NOT_QUEUE)
      reply = connection.call(DBus::BUS_NAME, DBus::BUS_PATH, DBus::BUS_INTERFACE, "RequestName", "su", writer.to_slice)
      code = reply.body.first?.try(&.as_i?)
      if code == NAME_REPLY_PRIMARY_OWNER || code == NAME_REPLY_ALREADY_OWNER
        Log.info { "通知を受け取るサービスがほかに無いため、代わりを務める" } unless @serving
        @serving = true
        stop_monitor
      else
        yield_to_owner
      end
    end

    private def yield_to_owner : Nil
      Log.info { "通知を受け取るサービスがほかにあるため、バスの監視で読む" } if @serving || !@monitor_running
      @serving = false
      start_monitor
    end

    # 名前のやり取りをする接続へ届いた 1 通を処理する。
    def handle_control(connection : DBus::Connection, message : DBus::Message) : Nil
      case message.type
      when .method_call?
        serve_call(connection, message)
      when .signal?
        return unless message.interface == DBus::BUS_INTERFACE
        name = message.body[0]?.try(&.as_s?)
        return unless name == BUS_NAME

        case message.member
        when "NameLost"
          yield_to_owner
        when "NameOwnerChanged"
          owner = message.body[2]?.try(&.as_s?) || ""
          if owner.empty?
            claim(connection)
          elsif owner != connection.unique_name
            yield_to_owner
          end
        end
      end
    end

    # 通知を受け取るサービスとして、呼び出しへ答える。
    private def serve_call(connection : DBus::Connection, message : DBus::Message) : Nil
      case {message.interface, message.member}
      when {INTERFACE, "Notify"}
        parsed = Parser.parse(message)
        unless parsed
          connection.reply_error(message, "org.freedesktop.DBus.Error.InvalidArgs", "unexpected arguments")
          return
        end
        writer = DBus::Writer.new
        id = parsed.replaces_id == 0 ? next_id : parsed.replaces_id
        writer.uint32(id)
        connection.reply(message, "u", writer.to_slice)
        @on_notification.call(parsed)
        @on_identified.try(&.call(parsed, id))
      when {INTERFACE, "GetCapabilities"}
        # 表示は XSOverlay が行う。本文を出せることだけを伝え、操作のボタンや装飾は名乗らない。
        writer = DBus::Writer.new
        writer.strings(["body"])
        connection.reply(message, "as", writer.to_slice)
      when {INTERFACE, "GetServerInformation"}
        writer = DBus::Writer.new
        writer.string("KxNotifyUtils")
        writer.string("limit7412")
        writer.string(@version)
        writer.string("1.2")
        connection.reply(message, "ssss", writer.to_slice)
      when {INTERFACE, "CloseNotification"}, {"org.freedesktop.DBus.Peer", "Ping"}
        connection.reply(message)
      when {"org.freedesktop.DBus.Introspectable", "Introspect"}
        writer = DBus::Writer.new
        writer.string(INTROSPECTION)
        connection.reply(message, "s", writer.to_slice)
      else
        connection.reply_error(message, "org.freedesktop.DBus.Error.UnknownMethod", "unknown method")
      end
    end

    private def next_id : UInt32
      @next_id = @next_id == UInt32::MAX ? 1_u32 : @next_id + 1
    end

    private def start_monitor : Nil
      return if @monitor_running
      @monitor_running = true
      generation = (@monitor_generation += 1)
      spawn(name: "desktop-notification-monitor") { run_monitor(generation) }
    end

    private def stop_monitor : Nil
      @monitor_generation += 1
      @monitor_running = false
      @monitor.try(&.close)
      @monitor = nil
    end

    # 監視の接続を保ち、切れたらつなぎ直す。止められたら終える。
    private def run_monitor(generation : Int32) : Nil
      while monitoring?(generation)
        begin
          connection = @connect.call
          unless monitoring?(generation)
            connection.close
            break
          end
          @monitor = connection
          writer = DBus::Writer.new
          writer.strings(MONITOR_RULES)
          writer.uint32(0_u32)
          connection.call(DBus::BUS_NAME, DBus::BUS_PATH, "org.freedesktop.DBus.Monitoring", "BecomeMonitor", "asu", writer.to_slice)
          @failure_logged = false
          while monitoring?(generation)
            observe(connection.next_message)
          end
        rescue exception
          log_failure(exception) if monitoring?(generation)
        ensure
          connection.try(&.close)
          @monitor = nil if monitoring?(generation)
        end
        wait_retry if monitoring?(generation)
      end
    end

    private def monitoring?(generation : Int32) : Bool
      !@stopped && generation == @monitor_generation
    end

    # 監視の接続へ届いた 1 通を見る。Notify の呼び出しと、その返事だけを拾う。
    #
    # 新しい通知の番号は、通知サービスの返事に入っている。
    # 呼び出しを送り主と通し番号で覚えておき、返事が来たら番号と結び付ける。
    def observe(message : DBus::Message) : Nil
      case message.type
      when .method_call?
        return unless message.interface == INTERFACE && message.member == "Notify"
        parsed = Parser.parse(message)
        return unless parsed
        @on_notification.call(parsed)
        if parsed.replaces_id == 0 && !message.sender.empty?
          @pending.shift if @pending.size >= PENDING_LIMIT
          @pending[{message.sender, message.serial}] = parsed
        end
      when .method_return?, .error?
        parsed = @pending.delete({message.destination, message.reply_serial})
        return unless parsed && message.type.method_return?
        id = message.body.first?.try(&.as_i?).try(&.to_u32!) || 0_u32
        @on_identified.try(&.call(parsed, id)) unless id == 0
      end
    end

    # 失敗は続けて起きるので、最初の 1 回だけを warn（入れ子のデスクトップのバスでは info）で残す。
    private def log_failure(exception : Exception) : Nil
      if @failure_logged
        Log.debug { "#{@bus_label}へつなげない: #{exception.message}" }
      else
        text = "#{@bus_label}から通知を読めない。#{@retry_wait.total_seconds.to_i} 秒おきにつなぎ直す: #{exception.message}"
        @warn_failures ? Log.warn { text } : Log.info { text }
        @failure_logged = true
      end
    end

    # つなぎ直すまで待つ。止められたら早く抜けられるよう、短く刻む。
    private def wait_retry : Nil
      deadline = Time.instant + @retry_wait
      until @stopped || Time.instant >= deadline
        sleep({0.5.seconds, @retry_wait}.min)
      end
    end
  end

  # デスクトップの通知を読む SourceRepository 実装。
  #
  # 通知は届いたときに Listener が溜め、poll_new がまとめて返す。
  # 差分の検出は要らない。バスが届けるのは新しく送られた通知だけである。
  #
  # 読むバスは、ユーザーのセッションバスと、入れ子のデスクトップのバス（NestedMonitors）である。
  # 通知の番号はバスごとに振られるので、置き換えの見分けではバスも合わせて見る。
  class Repository < Notify::SourceRepository
    Log = ::Log.for("desktop_notification")

    POLL_INTERVAL = 500.milliseconds

    # 溜めておく件数の上限。主ループが止まっている間に通知が続いても、メモリを使い続けない。
    QUEUE_LIMIT = 64

    # 内容を覚えておく通知の数の上限。超えたら古いものから忘れる。
    REMEMBERED = 128

    # ユーザーのセッションバスを表す、バスの名前。入れ子のデスクトップのバスは、ソケットのパスで表す。
    SESSION_BUS = ""

    @listener : Listener?
    @nested : NestedMonitors?

    # connect を渡さなければ、環境変数から決めたセッションバスへつなぎ、入れ子のデスクトップのバスも /proc から探す。
    # connect を渡したときに入れ子のデスクトップのバスも読むには、discover（探し方）と open（つなぎ方）も渡す。
    def initialize(
      @settings : Settings, @version : String, connect : Proc(DBus::Connection)? = nil,
      discover : Proc(Array(String))? = nil, open : Proc(String, DBus::Connection)? = nil,
      @rescan_interval : Time::Span = NestedMonitors::RESCAN_INTERVAL,
    )
      @connect = connect || -> do
        path = DBus::SocketConnection.session_bus_path || raise DBus::Error.new("セッションバスの場所が分からない")
        DBus::SocketConnection.open(path).as(DBus::Connection)
      end
      @discover = discover || (connect ? nil : -> { NestedBus.find(exclude: DBus::SocketConnection.session_bus_path) })
      @open = open || ->(path : String) { DBus::SocketConnection.open(path).as(DBus::Connection) }
      @queue = [] of Notify::Incoming
      # バスと通知の番号ごとの、直近の内容。
      @last = {} of {String, UInt32} => String
    end

    def source_id : String
      SOURCE_ID
    end

    def poll_interval : Time::Span
      POLL_INTERVAL
    end

    def start : Nil
      listener = Listener.new(
        @settings.serve, @connect, @version, ->(notification : Notification) { accept(notification) },
        on_identified: ->(notification : Notification, id : UInt32) { identify(notification, id) })
      @listener = listener
      listener.start
      start_nested
    end

    def stop : Nil
      @listener.try(&.stop)
      @listener = nil
      @nested.try(&.stop)
      @nested = nil
    end

    # 監視している、入れ子のデスクトップのバスのソケット。
    def nested_paths : Array(String)
      @nested.try(&.paths) || [] of String
    end

    private def start_nested : Nil
      discover = @discover
      return unless @settings.nested && discover

      nested = NestedMonitors.new(
        discover, @open, @version,
        ->(notification : Notification, bus : String) { accept(notification, bus) },
        ->(notification : Notification, id : UInt32, bus : String) { identify(notification, id, bus) },
        @rescan_interval)
      @nested = nested
      nested.start
    end

    # バスへつながっているか。ダッシュボードの状態に使う。
    def connected? : Bool
      @listener.try(&.connected?) || false
    end

    # 通知を受け取るサービスを務めているか。
    def serving? : Bool
      @listener.try(&.serving?) || false
    end

    def poll_new : Array(Notify::Incoming)
      result = @queue
      @queue = [] of Notify::Incoming
      result
    end

    # 受け取った通知を溜める。
    #
    # 置き換え（replaces_id が 0 でないもの）で、置き換える相手と内容が同じなら捨てる。
    # 進み具合を表す通知は、同じ文面のまま何度も送り直される。そのたびに視界へ出すことになる。
    #
    # 比べる相手は通知の番号で決める。アプリごとの直近の内容と比べると、
    # 同じアプリが 2 つの通知を並べて更新しているときに、内容の変わった置き換えまで捨ててしまう。
    def accept(notification : Notification, bus : String = SESSION_BUS) : Nil
      # 件名と本文はログへ書かない。届いたかどうかを確かめるのに要るのは、送り主と、どのバスに流れたかである。
      Log.debug do
        "通知を受け取った: app_id=#{notification.app_id} app_name=#{notification.app_name} " \
        "replaces_id=#{notification.replaces_id} bus=#{bus_name(bus)}"
      end
      content = content_of(notification)
      if notification.replaces_id != 0
        if @last[{bus, notification.replaces_id}]? == content
          Log.debug { "内容の変わらない置き換えを捨てた: #{notification.app_id}" }
          return
        end
        remember(bus, notification.replaces_id, content)
      end

      if @queue.size >= QUEUE_LIMIT
        Log.warn { "通知が溜まりすぎたため捨てた: #{notification.app_id}" }
        return
      end
      @queue << notification.to_incoming
    end

    # 新しい通知に付いた番号を覚える。あとの置き換えを、この内容と比べる。
    def identify(notification : Notification, id : UInt32, bus : String = SESSION_BUS) : Nil
      remember(bus, id, content_of(notification)) unless id == 0
    end

    private def bus_name(bus : String) : String
      bus == SESSION_BUS ? "session" : bus
    end

    # アプリの識別子も含める。番号が一巡して別のアプリの通知に付いても、同じ内容とは見なさない。
    private def content_of(notification : Notification) : String
      "#{notification.app_id}\n#{notification.summary}\n#{notification.body}"
    end

    private def remember(bus : String, id : UInt32, content : String) : Nil
      key = {bus, id}
      @last.delete(key)
      @last.shift if @last.size >= REMEMBERED
      @last[key] = content
    end
  end
end
