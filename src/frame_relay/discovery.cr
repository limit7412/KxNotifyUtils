require "log"
require "socket"
require "../mdns/packet"
require "./models"

module FrameRelay
  MDNS_ADDRESS = "224.0.0.251"
  MDNS_PORT    = 5353
  # mDNS のパケット 1 つの上限（RFC 6762 17 節）。
  MAX_PACKET_SIZE = 9000

  # 中継の場所。
  record Location, host : String, port : Int32

  # 中継を探す境界。PC 版が接続のたびに呼ぶ。
  abstract class Locator
    # 見つかった中継の場所。見つからなければ nil を返す。
    abstract def locate : Location?
  end

  # mDNS で問い合わせて探す実装。
  #
  # 接続先のアドレスには、応答の送信元を使う。
  # Frame の IP アドレスは DHCP で変わるため、設定に書いた値より、いま応えた相手のほうが確かである。
  class MdnsLocator < Locator
    Log = ::Log.for("frame_relay")

    # 応答を待つ長さ。同じ LAN の中で応えるものであり、長く待っても見つかる見込みは増えない。
    TIMEOUT = 1.second

    def initialize(@group : Socket::IPAddress = Socket::IPAddress.new(MDNS_ADDRESS, MDNS_PORT), @timeout : Time::Span = TIMEOUT)
    end

    def locate : Location?
      socket = UDPSocket.new
      begin
        socket.bind("0.0.0.0", 0)
        socket.send(::Mdns.query(SERVICE), @group)
        deadline = Time.instant + @timeout
        buffer = Bytes.new(MAX_PACKET_SIZE)
        loop do
          remaining = deadline - Time.instant
          return nil unless remaining.positive?
          socket.read_timeout = remaining
          size, sender = socket.receive(buffer)
          port = ::Mdns.find_port(buffer[0, size], INSTANCE)
          return Location.new(sender.address, port) if port
        end
      rescue IO::TimeoutError
        nil
      rescue ex : Socket::Error | IO::Error
        # ネットワークにつながっていない間は送信そのものが失敗する。探せなかったものとして扱う。
        Log.debug { "中継を mDNS で探せなかった: #{ex.message}" }
        nil
      ensure
        socket.close
      end
    end
  end

  # mDNS の問い合わせに応えて、中継の場所を名乗る。Frame 版が動かす。
  #
  # 5353 番は OS の mDNS 実装（avahi など）も使っている。
  # アドレスとポートの再利用を許して bind し、同じグループに加わる。
  # bind できない環境では名乗らずに続ける。PC 版は設定に書いたホストへ接続しに行く。
  class Advertiser
    Log = ::Log.for("frame_relay")

    def initialize(
      @port : Int32,
      @version : String,
      @host : String = "#{System.hostname}.local",
      @bind_port : Int32 = MDNS_PORT,
      @join_group : Bool = true,
    )
      @socket = nil.as(UDPSocket?)
      @stopping = false
    end

    # 待ち受けを始める。始められたら true を返す。
    def start : Bool
      socket = UDPSocket.new
      socket.reuse_address = true
      socket.reuse_port = true
      socket.bind("0.0.0.0", @bind_port)
      socket.join_group(Socket::IPAddress.new(MDNS_ADDRESS, MDNS_PORT)) if @join_group
      @socket = socket
      @stopping = false
      spawn(name: "frame-relay-mdns") { serve(socket) }
      Log.info { "mDNS で中継を名乗る: #{INSTANCE} (port #{@port})" }
      true
    rescue ex
      Log.warn { "mDNS で名乗れなかった。PC 版には Frame のホストを設定してもらう必要がある: #{ex.message}" }
      socket.try(&.close) rescue nil
      @socket = nil
      false
    end

    def stop : Nil
      @stopping = true
      @socket.try(&.close) rescue nil
      @socket = nil
    end

    # 実際に待ち受けているポート。spec で使う。
    def local_port : Int32?
      @socket.try(&.local_address.port)
    end

    # 問い合わせへの応答。応えない問い合わせなら nil を返す。
    def answer(packet : Bytes) : Bytes?
      asked = ::Mdns.questions(packet).any? do |question|
        next false unless {::Mdns::TYPE_PTR, ::Mdns::TYPE_SRV, ::Mdns::TYPE_ANY}.includes?(question.type)
        question.name.compare(SERVICE, case_insensitive: true) == 0 ||
          question.name.compare(INSTANCE, case_insensitive: true) == 0
      end
      return nil unless asked

      ::Mdns.announcement(SERVICE, INSTANCE, @host, @port, ["version=#{@version}", "protocol=#{PROTOCOL}"])
    end

    private def serve(socket : UDPSocket) : Nil
      buffer = Bytes.new(MAX_PACKET_SIZE)
      until @stopping
        size, sender = socket.receive(buffer)
        response = answer(buffer[0, size])
        next unless response

        # 送信元へ直接返す。
        # 一時ポートからの問い合わせは、ユニキャストの応答を求めている（RFC 6762 6.7 節）。
        # 5353 番からの問い合わせにも送信元へ返す。相手は 5353 番で待ち受けており、そのまま届く。
        socket.send(response, sender)
      end
    rescue ex
      Log.debug { "mDNS の待ち受けを終えた: #{ex.message}" } unless @stopping
    end
  end
end
