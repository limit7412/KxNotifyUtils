require "log"
require "uri"
require "../frame_relay/discovery"
require "../frame_relay/models"
require "./models"
require "./websocket_repository"

module XSOverlay
  # Steam Frame の中継へ送るシンク実装。
  #
  # 中継は XSOverlay と同じ形のエンベロープを受けるため、送信は WebSocket のシンクをそのまま使う。
  # 違うのは接続先だけである。つなぐたびに mDNS で中継を探し、
  # 見つからないか、見つけた相手につながらなければ設定のホストとポートへつなぐ。クエリには共有トークンを付ける。
  #
  # 中継は Frame の XSOverlay につながっている間だけ接続を受ける。
  # connected? が真であることは、通知が Frame の XSOverlay まで届く状態であることを表す。
  class RelayRepository < WebsocketRepository
    # 中継の版が食い違っていたときに呼ぶ。引数は中継の版である。
    property on_version_mismatch : Proc(String, Nil)? = nil

    # 中継が名乗った版。挨拶を受けるまでは nil である。
    getter relay_version : String? = nil

    def initialize(settings : Settings, @locator : FrameRelay::Locator, @version : String)
      super(settings)
      @attempted = false
      @greeted = false
      @use_configured = false
      self.on_text = ->(text : String) { receive(text) }
    end

    def peer_name : String
      "Steam Frame の中継"
    end

    # 接続先を決める。
    #
    # mDNS で見つけた中継を先に試す。Frame の IP アドレスは DHCP で変わるためである。
    # ただし、見つけた相手が利用者の Frame とは限らない。
    # 同じ LAN に別の Frame があると、その中継も同じ名前で応え、応答の早いほうが選ばれる。
    # トークンが違う中継は接続を拒むので、直前の試行で挨拶まで届かなかったら、
    # 探索の結果と設定のホストを入れ替えて試す。
    # 挨拶まで届いた側は、次につなぎ直すときも先に試す。
    def endpoint : String
      @use_configured = !@use_configured if @attempted && !@greeted
      @attempted = true
      @greeted = false

      configured = FrameRelay::Location.new(@settings.frame_host, @settings.frame_relay_port)
      location = @use_configured ? configured : (@locator.locate || configured)
      host = location.host.includes?(':') ? "[#{location.host}]" : location.host
      query = URI::Params.encode({"client" => CLIENT_NAME, "token" => @settings.frame_token})
      "ws://#{host}:#{location.port}/?#{query}"
    end

    # 中継が受ける大きさを超える通知は、アイコンを落として送る。
    #
    # アイコンに大きな画像を設定すると、base64 にした通知が中継の上限を超える。
    # 中継は超えたメッセージを捨てるが、PC 版からは書き込めた時点で送れたように見え、
    # UDP での送り直しも起きない。本文を届けるほうを優先する。
    def send_message(message : Notify::Message) : Bool
      notification = NotificationObject.from_message(message)
      text = Envelope.for(notification).to_json
      if text.bytesize > FrameRelay::MAX_MESSAGE_BYTES
        Log.warn { "通知が中継の上限（#{FrameRelay::MAX_MESSAGE_BYTES} バイト）を超えるため、アイコンを省いて送る" }
        text = Envelope.for(notification.without_base64_icon).to_json
      end
      send_raw(text)
    end

    private def receive(text : String) : Nil
      hello = FrameRelay::Hello.parse?(text)
      return unless hello

      @greeted = true
      changed = @relay_version != hello.version
      @relay_version = hello.version
      return unless changed && hello.version != @version

      Log.warn { "Steam Frame の中継の版（#{hello.version}）が PC 版（#{@version}）と違う" }
      @on_version_mismatch.try(&.call(hello.version))
    end
  end
end
