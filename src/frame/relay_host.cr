require "log"
require "socket"
require "../frame_relay/discovery"
require "../frame_relay/models"
require "../frame_relay/server"
require "../xsoverlay/websocket_repository"
require "./config"

module Frame
  # PC 版からの中継の待ち受けを、常駐の間ずっと受け持つ。
  #
  # 中継のポートを取れなくても例外を外へ出さない。
  # 常駐は、Frame の中で出た通知とダッシュボードのタブも受け持っている。
  # ポートが取れないだけで常駐ごと終えると、中継と関係のないそれらまで止まる。
  # 取れなかったポートは、tick のたびに間隔を空けて取り直す。
  class RelayHost
    Log = ::Log.for("frame_relay")

    # 取り直す間隔。相手が常に待ち受けているポートなら何度試しても取れないため、短くはしない。
    RETRY_INTERVAL = 30.seconds

    getter server : FrameRelay::Server?

    # advertiser は、待ち受けたポートを mDNS で名乗るものを作る。名乗らないなら nil を返す。
    def initialize(
      @upstream : XSOverlay::WebsocketRepository,
      @version : String,
      @on_forwarded : String -> Nil,
      @advertiser : Int32 -> FrameRelay::Advertiser? = ->(port : Int32) { FrameRelay::Advertiser.new(port, version).as(FrameRelay::Advertiser?) },
      @bind : String = "0.0.0.0",
    )
      @settings = RelaySection.new
      @settings.enabled = false
      @announcement = nil.as(FrameRelay::Advertiser?)
      @retry_at = nil.as(Time::Instant?)
      # 最後に待ち受けられなかったポート。同じ失敗のログを重ねないために持つ。
      @failed_port = nil.as(Int32?)
    end

    # 設定を渡して待ち受けを始める。動いていれば止めてから始め直す。待ち受けられたかを返す。
    #
    # 始め直すと、つながっている PC 版は切れてつなぎ直す。
    def start(settings : RelaySection, now : Time::Instant = Time.instant) : Bool
      stop
      @settings = RelaySection.from_json(settings.to_json)
      listen(now)
    end

    # 名乗るかどうかだけを変える。待ち受けには触らないので、PC 版との接続は切れない。
    def advertise=(enabled : Bool) : Nil
      @settings.advertise = enabled
      announce
    end

    # 件名の印を、動いている中継へそのまま渡す。次の通知から使われ、PC 版との接続は切れない。
    def title_prefix=(value : String) : Nil
      @settings.title_prefix = value
      @server.try(&.title_prefix=(value))
    end

    # 待ち受けを止める。次に start を呼ぶまで、取り直しもしない。
    def stop : Nil
      @retry_at = nil
      @settings.enabled = false
      @announcement.try(&.stop)
      @announcement = nil
      @server.try(&.stop)
      @server = nil
    end

    # 待ち受けられずにいる中継を、間隔を空けて取り直す。主ループの 1 拍ごとに呼ぶ。
    def tick(now : Time::Instant = Time.instant) : Nil
      at = @retry_at
      return unless at && now >= at

      listen(now)
    end

    # 設定では中継を使うことになっているか。
    def enabled? : Bool
      @settings.enabled
    end

    # 待ち受けているか。
    def listening? : Bool
      !@server.nil?
    end

    # 設定されているポート。
    def port : Int32
      @settings.port
    end

    # つながっている PC 版の数。
    def client_count : Int32
      @server.try(&.client_count) || 0
    end

    private def listen(now : Time::Instant) : Bool
      @retry_at = nil
      return false unless @settings.enabled

      if @settings.token.empty?
        # トークンが無いまま受け付けると、同じ LAN のどの機器からでも通知を出せてしまう。
        # トークンは設定を変えないと入らないので、取り直しはしない。
        Log.error { "共有トークンが設定されていないため、中継を始めない。`kx-notify-utils install` を実行する必要がある" }
        return false
      end

      server = FrameRelay::Server.new(@upstream, @settings.token, @settings.port, @version, @bind)
      server.title_prefix = @settings.title_prefix
      server.on_forwarded = @on_forwarded
      begin
        server.start
      rescue exception : Socket::Error
        # 取り直しのたびに同じ行を重ねないよう、2 度目からは debug にする。
        retrying = @failed_port == @settings.port
        @failed_port = @settings.port
        message = "中継のポート #{@settings.port} で待ち受けられなかった。#{RETRY_INTERVAL.total_seconds.to_i} 秒ごとに取り直す"
        retrying ? Log.debug(exception: exception) { message } : Log.error(exception: exception) { message }
        @retry_at = now + RETRY_INTERVAL
        return false
      end
      @failed_port = nil
      @server = server
      announce
      true
    end

    # 設定と待ち受けの状態に合わせて、mDNS で名乗るのを始めるか止める。
    private def announce : Nil
      @announcement.try(&.stop)
      @announcement = nil
      return unless @settings.advertise && (server = @server)

      @announcement = @advertiser.call(server.port)
      @announcement.try(&.start)
    end
  end
end
