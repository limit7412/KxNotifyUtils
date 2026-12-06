require "log"
require "socket"
require "../notify/models"
require "../notify/repository"
require "./models"

module XSOverlay
  # レガシーの UDP 通知 API へ送るシンク実装（仕様書 4.4 節）。
  #
  # 用途は 2 つある。
  # 1 つは PC の XSOverlay で WebSocket に問題が出た場合の退避手段で、ドキュメント上は非推奨とする。
  # もう 1 つは Steam Frame の XSOverlay への送信である。
  # Frame の XSOverlay は WebSocket を 127.0.0.1 でしか待ち受けず、PC から届くのは UDP だけである。
  #
  # エンベロープには包まず、UDP 用の通知オブジェクトをそのまま送る。
  # 届いたかどうかも、相手が動いているかどうかも、送る側からは分からない。
  class UdpRepository < Notify::PostRepository
    Log = ::Log.for("xsoverlay")

    # 名前を引き直すまでの時間。
    #
    # ソケットは接続先の IP アドレスを覚えたまま使い回す。
    # Frame の IP アドレスは DHCP の割り当てで変わり、変わった後も UDP の送信は失敗しないため、
    # 引き直さなければ通知が届かないまま気付けない。
    RESOLVE_TTL = 60.seconds

    # 開けなかった後に、次に開こうとするまでの時間。
    #
    # 名前を引けないホストでは、引き終わるまで数秒待たされる。
    # 通知のたびに引き直すと、Frame の電源が入っていない間、中継全体がその待ちで遅れ続ける。
    RETRY_INTERVAL = 30.seconds

    property settings : Settings

    def initialize(@settings : Settings)
      @socket = nil.as(UDPSocket?)
      @opened_at = nil.as(Time::Instant?)
      @failed_at = nil.as(Time::Instant?)
      @max_bytes = LegacyNotificationObject::UNFRAGMENTED_BYTES
      @logged_address = nil.as(String?)
    end

    def sink_id : String
      SINK_ID
    end

    def start : Nil
      open_socket
    end

    def stop : Nil
      @socket.try(&.close) rescue nil
      @socket = nil
      @opened_at = nil
    end

    def send_message(message : Notify::Message) : Bool
      # 開けていなければ送るときに開き直す。
      # シンクは設定が変わるまで作り直されないため、ここで開き直さないと
      # 起動時の一度の失敗だけで、以降の通知がすべて捨てられ続ける。
      socket = current_socket
      return false unless socket

      socket.send(LegacyNotificationObject.from_message(message).to_datagram(@max_bytes))
      true
    rescue ex
      Log.warn(exception: ex) { "UDP での送信に失敗した" }
      # 壊れたソケットを持ち続けず、次の通知で開き直す。
      stop
      false
    end

    # 送信に使うソケット。古くなっていれば名前を引き直して開き直す。
    private def current_socket : UDPSocket?
      socket = @socket
      opened_at = @opened_at
      if socket && opened_at && Time.instant - opened_at < RESOLVE_TTL
        return socket
      end

      if failed_at = @failed_at
        return nil if Time.instant - failed_at < RETRY_INTERVAL
      end

      stop
      open_socket
    end

    private def open_socket : UDPSocket?
      host = @settings.host
      port = @settings.udp_port
      address = resolve(host, port)

      socket = UDPSocket.new(address.family)
      socket.connect(address)
      recovered = !@failed_at.nil?
      @socket = socket
      @opened_at = Time.instant
      @failed_at = nil
      @max_bytes = max_bytes_for(address)
      # 引き直しのたびに同じ行を書くと、通知が続く間 1 分ごとにログが増える。
      # 接続先が分かる行は、IP アドレスが変わったときと、失敗から戻ったときだけ出す。
      if recovered || @logged_address != address.address
        Log.info { "XSOverlay へ UDP で送信する: #{host}:#{port} (#{address.address})" }
      end
      @logged_address = address.address
      socket
    rescue ex
      Log.error(exception: ex) { "UDP ソケットを開けなかった: #{@settings.host}:#{@settings.udp_port}" }
      @failed_at = Time.instant
      @opened_at = nil
      @socket = nil
    end

    # IPv4 を先に引く。
    #
    # XSOverlay の UDP の受け口は IPv4 で待ち受けている。
    # localhost を IPv6 から引くと ::1 へ送ることになり、エラーにならないまま届かない。
    private def resolve(host : String, port : Int32) : Socket::IPAddress
      Socket::Addrinfo.udp(host, port, Socket::Family::INET).first.ip_address
    rescue Socket::Addrinfo::Error
      Socket::Addrinfo.udp(host, port, Socket::Family::INET6).first.ip_address
    end

    # 自分のマシン宛てなら分割の心配が無いので、データグラムの上限まで使う。
    private def max_bytes_for(address : Socket::IPAddress) : Int32
      if address.loopback?
        LegacyNotificationObject::MAX_DATAGRAM_BYTES
      else
        LegacyNotificationObject::UNFRAGMENTED_BYTES
      end
    end
  end
end
