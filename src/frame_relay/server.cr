require "http/server"
require "log"
require "../xsoverlay/websocket_repository"
require "./models"

module FrameRelay
  # LAN から WebSocket を受け、通知だけを Frame の XSOverlay へ渡すサーバー。
  #
  # 接続を受けるのは、XSOverlay につながっている間だけにする。
  # PC 版は「中継に接続できている」ことを「Frame の XSOverlay へ届く」ことの印として使う。
  # XSOverlay が動いていない間も接続を保つと、PC 版は届かない通知を送信済みとして数えてしまう。
  class Server
    Log = ::Log.for("frame_relay")

    # 同時に受ける接続の上限。PC は普通 1 台であり、多くを受ける理由が無い。
    MAX_CLIENTS = 4

    getter port : Int32

    # XSOverlay へ渡せたメッセージを受け取る。Frame 版のダッシュボードが直近の通知を出すために使う。
    property on_forwarded : String -> Nil = ->(_text : String) { }

    # PC から来た通知の件名の頭へ足す印。空なら足さない。動いている間に差し替えてよい。
    property title_prefix : String = ""

    def initialize(
      @upstream : XSOverlay::WebsocketRepository,
      @token : String,
      @port : Int32 = DEFAULT_PORT,
      @version : String = "",
      @bind : String = "0.0.0.0",
    )
      @clients = [] of HTTP::WebSocket
      @server = nil.as(HTTP::Server?)
      @upstream.on_text = ->(text : String) { broadcast(text) }
      @upstream.on_disconnected = -> { drop_clients }
    end

    # つながっている PC の数。
    def client_count : Int32
      @clients.size
    end

    # 待ち受けを始める。実際に待ち受けたポートを返す。port に 0 を渡すと空きポートを使う。
    def start : Int32
      websocket = HTTP::WebSocketHandler.new { |socket, _context| accept(socket) }
      server = HTTP::Server.new([Gate.new(self), websocket])
      address = server.bind_tcp(@bind, @port)
      @server = server
      @port = address.port
      # 始めた直後に止められると、この fiber が動く前にサーバーが閉じている。
      spawn(name: "frame-relay-server") { server.listen unless server.closed? }
      Log.info { "中継を待ち受ける: #{@bind}:#{@port}" }
      @port
    end

    def stop : Nil
      drop_clients
      @server.try(&.close) rescue nil
      @server = nil
    end

    # 接続を受けてよいか。受けられないときは、返す HTTP の状態を返す。
    def refusal(request : HTTP::Request) : HTTP::Status?
      unless Token.match?(@token, request.query_params["token"]?)
        return HTTP::Status::UNAUTHORIZED
      end
      return HTTP::Status::SERVICE_UNAVAILABLE unless @upstream.connected?
      return HTTP::Status::SERVICE_UNAVAILABLE if @clients.size >= MAX_CLIENTS
      nil
    end

    private def accept(socket : HTTP::WebSocket) : Nil
      @clients << socket
      Log.info { "PC が中継に接続した（#{@clients.size} 台）" }

      socket.on_message { |text| forward(socket, text) }
      socket.on_close do |_code, _reason|
        @clients.delete(socket)
        Log.info { "PC が中継から切断した（#{@clients.size} 台）" }
      end
      socket.send(Hello.new(@version).to_envelope)
    rescue ex
      Log.warn(exception: ex) { "中継の接続を受けられなかった" }
      @clients.delete(socket)
    end

    private def forward(socket : HTTP::WebSocket, text : String) : Nil
      unless Filter.allowed?(text)
        Log.warn { "通知以外のメッセージを受けたため捨てた" }
        return
      end

      # 渡せなかったら接続を切る。PC 版が切断を見て、別の経路へ切り替えられるようにする。
      # 直近の通知へは、印を足す前のものを渡す。ダッシュボードは PC から来たことを別に表している。
      if @upstream.send_raw(Filter.with_title_prefix(text, @title_prefix))
        @on_forwarded.call(text)
      else
        close(socket)
      end
    end

    private def broadcast(text : String) : Nil
      @clients.dup.each do |socket|
        socket.send(text)
      rescue
        close(socket)
      end
    end

    private def drop_clients : Nil
      clients = @clients.dup
      return if clients.empty?
      Log.info { "XSOverlay との接続が切れたため、PC との接続を閉じる" }
      clients.each { |socket| close(socket) }
    end

    private def close(socket : HTTP::WebSocket) : Nil
      @clients.delete(socket)
      socket.close rescue nil
    end

    # WebSocket へ切り替える前に、トークンと XSOverlay への接続を確かめる。
    private class Gate
      include HTTP::Handler

      def initialize(@server : Server)
      end

      def call(context : HTTP::Server::Context)
        if status = @server.refusal(context.request)
          context.response.status = status
          context.response.close
          return
        end
        call_next(context)
      end
    end
  end
end
