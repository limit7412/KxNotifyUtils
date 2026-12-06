require "http/web_socket"
require "log"
require "uri"
require "../notify/models"
require "../notify/repository"
require "./models"

module XSOverlay
  # XSOverlay の WebSocket API へ送るシンク実装（仕様書 4.4 節）。
  #
  # 接続の維持は専用のファイバに閉じ、send_message は接続済みのときだけ送る。
  # 未接続の間に発生した通知はキューせず破棄する。
  # XSOverlay が動いていない状況とは VR 外である可能性が高く、
  # そのとき通知は通常のトーストで見えているため、後からまとめて HMD へ流す価値がないからである。
  class WebsocketRepository < Notify::PostRepository
    Log = ::Log.for("xsoverlay")

    # 再接続の待ち時間。切断が続く間は最大値まで倍にしていく。
    BACKOFF_MIN = 1.second
    BACKOFF_MAX = 30.seconds

    # 接続が安定したとみなす長さ。
    # これより長く続いた接続が切れたときだけ、待ち時間を初期値へ戻す。
    STABLE_CONNECTION = 30.seconds

    # client クエリパラメータが無いと XSOverlay 側が接続を拒否するため、必ず付与する。
    CLIENT_NAME = "KxNotifyUtils"

    property settings : Settings
    getter? connected : Bool = false

    # 相手から届いたテキスト、接続、切断を受け取る。
    # Frame の中継が、XSOverlay の応答を PC へ返し、切断に合わせて PC との接続を閉じるために使う。
    property on_text : Proc(String, Nil)? = nil
    property on_connected : Proc(Nil)? = nil
    property on_disconnected : Proc(Nil)? = nil

    def initialize(@settings : Settings)
      @socket = nil.as(HTTP::WebSocket?)
      @stopping = false
      @backoff = BACKOFF_MIN
      @generation = 0
    end

    def sink_id : String
      SINK_ID
    end

    def endpoint : String
      "ws://#{url_host}:#{@settings.websocket_port}/?client=#{URI.encode_path_segment(CLIENT_NAME)}"
    end

    # ログに書く相手の名前。
    def peer_name : String
      "XSOverlay"
    end

    # URL に書くホスト。IPv6 のリテラルは角括弧で囲まないと、ポートの区切りと見分けられない。
    private def url_host : String
      host = @settings.host
      host.includes?(':') ? "[#{host}]" : host
    end

    # stop のあとにもう一度呼んでよい。
    #
    # stop は、再接続を待っているファイバをその場では終わらせられない。
    # そのまま始め直すと、古いファイバも待ちが明けてから接続を続け、
    # 同じ @socket と @connected を 2 本のファイバが書き換えてしまう。
    # 始めるたびに世代を進め、古い世代のファイバは次に目を覚ましたところで抜けさせる。
    def start : Nil
      @stopping = false
      @backoff = BACKOFF_MIN
      generation = (@generation += 1)
      spawn(name: "xsoverlay-websocket") { maintain_connection(generation) }
    end

    def stop : Nil
      @stopping = true
      @generation += 1
      @connected = false
      socket = @socket
      @socket = nil
      socket.try(&.close) rescue nil
    end

    def send_message(message : Notify::Message) : Bool
      send_raw(Envelope.for(NotificationObject.from_message(message)).to_json)
    end

    # 組み立て済みのエンベロープをそのまま送る。Frame の中継が、PC から受けたものを渡すために使う。
    def send_raw(text : String) : Bool
      socket = @socket
      return false unless @connected && socket

      socket.send(text)
      true
    rescue ex
      Log.warn(exception: ex) { "WebSocket への送信に失敗した" }
      @connected = false
      false
    end

    # 切断を検知したら指数バックオフで再接続する。
    private def maintain_connection(generation : Int32) : Nil
      until retired?(generation)
        connected_at = nil.as(Time::Span?)

        was_connected = false
        begin
          # 接続先は毎回決め直す。Frame の中継は、つなぐたびに mDNS で探し直す。
          uri = URI.parse(endpoint)
          socket = HTTP::WebSocket.new(uri)

          # 接続を張っている間に停止を頼まれていることがある。
          # そのときの @socket はまだ nil で stop が閉じられないため、ここで閉じて抜ける。
          if retired?(generation)
            socket.close rescue nil
            break
          end

          @socket = socket
          @connected = true
          was_connected = true
          connected_at = Time.monotonic
          # クエリは書かない。Frame の中継ではトークンが入っている。
          Log.info { "#{peer_name} へ接続した: #{uri.host}:#{uri.port}" }

          socket.on_message { |text| @on_text.try(&.call(text)) }
          socket.on_close do |_code, _reason|
            @connected = false if @socket.same?(socket)
          end
          @on_connected.try(&.call)
          socket.run
        rescue ex
          Log.debug { "#{peer_name} へ接続できない: #{ex.message}" }
        ensure
          # 止められたあとに始め直されていると、@socket は新しい世代の接続を指している。それには触らない。
          unless retired?(generation)
            @connected = false
            @socket = nil
          end
          @on_disconnected.try(&.call) if was_connected
        end

        break if retired?(generation)

        # 受け入れた直後に切られる状態では、接続のたびに待ち時間を戻すと毎秒つなぎ直してしまう。
        # 一定時間続いた接続が切れたときだけ戻す。
        if (started = connected_at) && Time.monotonic - started >= STABLE_CONNECTION
          @backoff = BACKOFF_MIN
        end

        # 一度もつながらなかった試行は debug に留める。
        # Frame の中継は Frame の電源が入っていない間ずっとつながらず、info では毎回の試行がログを埋める。
        if was_connected
          Log.info { "#{peer_name} との接続が切れた。#{@backoff.total_seconds.to_i} 秒後に再接続する" }
        else
          Log.debug { "#{peer_name} へ #{@backoff.total_seconds.to_i} 秒後に接続し直す" }
        end
        sleep @backoff
        break if retired?(generation)
        @backoff = {@backoff * 2, BACKOFF_MAX}.min
      end
    end

    # 止められたか、始め直されて自分が古い世代になったか。
    private def retired?(generation : Int32) : Bool
      @stopping || @generation != generation
    end
  end
end
