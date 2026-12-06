require "log"
require "../notify/models"
require "../notify/repository"
require "../notify/template_message_builder"
require "./battery"

module FrameSources
  BATTERY_SOURCE_ID = "frame_battery"
  # フィルタとルールが見る識別子。アプリ別ルールの match_app_id にこの値を書くと、残量の通知だけの設定を持てる。
  BATTERY_APP_ID = "kxnotifyutils.battery"

  # ソース実装：Frame 本体のバッテリーの残量。
  #
  # 残量は通知を切っていても読み続ける。ダッシュボードの札に出すためである。
  class BatterySource < Notify::SourceRepository
    POLL_INTERVAL = 60.seconds

    def initialize(
      @reader : BatteryReader,
      @translate : Proc(String, Hash(String, String), String),
      @enabled : Bool,
      low : Int32,
      critical : Int32,
    )
      @monitor = BatteryMonitor.new(@reader, low, critical)
    end

    # 設定を変えたときに呼ぶ。
    #
    # しきい値の判断を最初からやり直す。新しいしきい値をすでに下回っていれば、次に残量を読んだときに知らせる。
    # 直近に読んだ残量は引き継ぐ。次に読むまでの間、ダッシュボードの札を「読み取れません」にしないためである。
    def configure(enabled : Bool, low : Int32, critical : Int32) : Nil
      @enabled = enabled
      @monitor = BatteryMonitor.new(@reader, low, critical, @monitor.last)
    end

    def source_id : String
      BATTERY_SOURCE_ID
    end

    def poll_interval : Time::Span
      POLL_INTERVAL
    end

    # 直近に読んだ残量。
    def reading : BatteryReading?
      @monitor.last
    end

    def poll_new : Array(Notify::Incoming)
      notice = @monitor.poll
      return [] of Notify::Incoming unless notice && @enabled

      level = notice.level.critical? ? "critical" : "low"
      vars = {"percent" => notice.percent.to_s}
      [Notify::Incoming.new(
        source: BATTERY_SOURCE_ID,
        app_id: BATTERY_APP_ID,
        app_name: @translate.call("notify.frame_battery.app_name", {} of String => String),
        title: @translate.call("notify.frame_battery.#{level}.title", vars),
        body: @translate.call("notify.frame_battery.#{level}.body", vars),
        icon: Notify::Icon.builtin(notice.level.critical? ? "error" : "warning"),
      )]
    end
  end

  # 残量の通知を Notify::Message へ組み立てる。
  #
  # 整形は共通のものを使い、表示時間にだけ下限を設ける。
  # 既定の表示時間は 1 秒で、視界を塞がないことを優先した値である。
  # 残量の警告は見落とすと使用中に電源が切れるので、短い設定のままでも読める長さにする。
  class BatteryMessageBuilder < Notify::TemplateMessageBuilder
    MIN_TIMEOUT = 5.0

    def source_id : String
      BATTERY_SOURCE_ID
    end

    def build(incoming : Notify::Incoming, settings : ::Config::Resolved) : Notify::Message
      message = super
      return message if message.timeout >= MIN_TIMEOUT

      Notify::Message.new(
        title: message.title, body: message.body, icon: message.icon, timeout: MIN_TIMEOUT, sound: message.sound,
        volume: message.volume, source_app: message.source_app, hints: message.hints)
    end
  end

  # PC 版が中継につないでいる間、通知を PC 版に任せるソース。
  #
  # 外部サービスの障害検知は PC 版も同じ配信を見て出す。両方が出すと、同じ知らせが二重に見える。
  # 任せている間も内側のソースは読み続ける。読むのを止めると、PC 版が切れた直後に、
  # 止めていた間の変化をまとめて知らせることになる。読んだうえで捨てれば、前回との比較は進む。
  class DeferredSource < Notify::SourceRepository
    Log = ::Log.for("frame_sources")

    # 包んでいる通知元。設定だけを差し替えるときに使う。
    getter inner : Notify::SourceRepository

    def initialize(@inner : Notify::SourceRepository, @pc_connected : -> Bool)
    end

    def source_id : String
      @inner.source_id
    end

    def poll_interval : Time::Span
      @inner.poll_interval
    end

    def start : Nil
      @inner.start
    end

    def stop : Nil
      @inner.stop
    end

    def ready? : Bool
      @inner.ready?
    end

    # いま PC 版に任せているか。
    def deferring? : Bool
      @pc_connected.call
    end

    def poll_new : Array(Notify::Incoming)
      incoming = @inner.poll_new
      return incoming if incoming.empty? || !@pc_connected.call

      Log.info { "PC 版が接続しているため、#{source_id} の通知 #{incoming.size} 件を PC 版に任せる" }
      [] of Notify::Incoming
    end
  end
end
