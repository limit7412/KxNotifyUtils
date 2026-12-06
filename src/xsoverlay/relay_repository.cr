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
  # 見つからなければ設定のホストとポートへつなぐ。クエリには共有トークンを付ける。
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
      self.on_text = ->(text : String) { receive(text) }
    end

    def peer_name : String
      "Steam Frame の中継"
    end

    def endpoint : String
      location = @locator.locate ||
                 FrameRelay::Location.new(@settings.frame_host, @settings.frame_relay_port)
      host = location.host.includes?(':') ? "[#{location.host}]" : location.host
      query = URI::Params.encode({"client" => CLIENT_NAME, "token" => @settings.frame_token})
      "ws://#{host}:#{location.port}/?#{query}"
    end

    private def receive(text : String) : Nil
      hello = FrameRelay::Hello.parse?(text)
      return unless hello

      changed = @relay_version != hello.version
      @relay_version = hello.version
      return unless changed && hello.version != @version

      Log.warn { "Steam Frame の中継の版（#{hello.version}）が PC 版（#{@version}）と違う" }
      @on_version_mismatch.try(&.call(hello.version))
    end
  end
end
