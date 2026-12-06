require "log"
require "../notify/models"
require "../notify/repository"
require "./battery"

module FrameSources
  # Frame 版が自分で出す通知を、決めた間隔で確かめて XSOverlay へ送る。
  #
  # 通知元は 2 つある。
  #
  # - バッテリー：Frame 本体の残量。PC からは分からないので、いつでも Frame 版が出す。
  # - 外部サービスの障害検知：PC 版も同じ配信を見て出す。PC 版が中継につないでいる間は
  #   PC 版に任せ、Frame 版は出さない。両方が出すと、同じ知らせが二重に見える。
  #
  # Windows 版の中継（notify/usecase）は使わない。あちらはアプリごとのルールと睡眠時の停止を持ち、
  # 設定の型（config/models）ごと持ち込むことになる。Frame 版の通知元は数が少なく、決まった形で出せば足りる。
  class Runner
    Log = ::Log.for("frame_sources")

    BATTERY_INTERVAL = 60.seconds

    SOURCE_APP = "KxNotifyUtils"
    # 表示時間（秒）。残量の警告は見落とすと困るため、Windows 版の既定（1 秒）より長くする。
    TIMEOUT =   5.0
    VOLUME  =   0.5
    HEIGHT  = 120.0
    OPACITY =   0.9

    def initialize(
      @sink : Notify::PostRepository,
      @battery : BatteryMonitor?,
      @status : Notify::SourceRepository?,
      @translate : Proc(String, Hash(String, String), String),
      @pc_connected : -> Bool,
      @on_sent : Notify::Message -> Nil = ->(_message : Notify::Message) { },
    )
      @next_battery = Time.instant
      @suppressed_logged = false
    end

    # PC 版に任せて出していない通知元があるか。
    def suppressing? : Bool
      !@status.nil? && @pc_connected.call
    end

    # バッテリーの監視を差し替える。設定で有効と無効、しきい値を変えたときに使う。
    # 障害検知には触らない。作り直すと、続いている障害をもう一度知らせてしまう。
    def battery=(monitor : BatteryMonitor?) : Nil
      @battery = monitor
      @next_battery = Time.instant
    end

    # 障害検知を差し替える。前のものは止め、新しいものを始める。
    # バッテリーの監視には触らない。作り直すと、知らせ済みの残量をもう一度知らせてしまう。
    def status=(status : Notify::SourceRepository?) : Nil
      @status.try(&.stop)
      @status = status
      @suppressed_logged = false
      status.try(&.start)
    end

    # 直近に読んだバッテリーの残量。
    def battery_reading : BatteryReading?
      @battery.try(&.last)
    end

    def start : Nil
      @status.try(&.start)
    end

    def stop : Nil
      @status.try(&.stop)
    end

    # 主ループから繰り返し呼ぶ。
    def tick(now : Time::Instant = Time.instant) : Nil
      poll_battery(now)
      poll_status
    end

    private def poll_battery(now : Time::Instant) : Nil
      battery = @battery
      return unless battery
      return if now < @next_battery
      @next_battery = now + BATTERY_INTERVAL

      notice = battery.poll
      return unless notice

      level = notice.level.critical? ? "critical" : "low"
      vars = {"percent" => notice.percent.to_s}
      send(
        @translate.call("notify.frame_battery.#{level}.title", vars),
        @translate.call("notify.frame_battery.#{level}.body", vars),
        Notify::Icon.builtin(notice.level.critical? ? "error" : "warning"),
      )
    end

    # 配信は PC 版がつないでいる間も読み続ける。
    #
    # 読むのを止めると、PC 版が切れた直後に、止めていた間の変化をまとめて知らせることになる。
    # 読んだうえで捨てれば、前回との比較は進み、PC 版が知らせ済みの変化を繰り返さない。
    private def poll_status : Nil
      status = @status
      return unless status

      incoming = status.poll_new
      return if incoming.empty?

      if @pc_connected.call
        Log.info { "PC 版が接続しているため、障害検知の通知 #{incoming.size} 件を PC 版に任せる" }
        return
      end
      # 題名にはサービスの名前を前置きする。
      # 配信の題名は「一部障害」「復旧」といった状態だけで、どのサービスのことかは app_name にある。
      # PC 版の既定の題名（{app_name}: {title}）と同じ形にする。
      incoming.each do |item|
        send("#{item.app_name}: #{item.title}", item.body, item.icon || Notify::Icon.builtin("warning"))
      end
    end

    private def send(title : String, body : String, icon : Notify::Icon) : Nil
      message = Notify::Message.new(
        title: title, body: body, icon: icon, timeout: TIMEOUT, sound: "default", volume: VOLUME,
        source_app: SOURCE_APP, hints: Notify::DisplayHints.new(height: HEIGHT, opacity: OPACITY))
      if @sink.send_message(message)
        @on_sent.call(message)
      else
        Log.warn { "XSOverlay へ渡せなかったため通知を捨てた: #{title}" }
      end
    end
  end
end
