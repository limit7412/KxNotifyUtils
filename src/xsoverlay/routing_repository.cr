require "log"
require "../notify/models"
require "../notify/repository"
require "./models"
require "./relay_repository"
require "./udp_repository"
require "./websocket_repository"

module XSOverlay
  # 通知ごとに、PC の XSOverlay と Steam Frame の XSOverlay のどちらへ送るかを決めるシンク実装。
  #
  # 送り先は 1 つに決める。
  # PC と Frame の両方で XSOverlay が動く構成があり、両方へ送ると同じ通知が二重に見える。
  #
  # Frame への経路は 2 つある。
  # Frame 版の KxNotifyUtils が入っていれば、その中継へ WebSocket で送る。
  # アイコン付きの通知が届き、届く状態かどうかも接続の有無で分かる。
  # 入っていなければ、Frame の XSOverlay へ UDP で直接送る。
  # Frame の XSOverlay は WebSocket を 127.0.0.1 でしか待ち受けず、PC から直接届くのは UDP だけだからである。
  class RoutingRepository < Notify::PostRepository
    Log = ::Log.for("xsoverlay")

    # 通知を送る先。ログと spec で使う。
    enum Route
      Pc
      FrameRelay
      FrameUdp
    end

    # 設定から PC 宛てと Frame 宛てのシンクを作って組み立てる。
    #
    # frame_hmd は、いま使っている HMD が Steam Frame かを返す。
    # 中継のシンクは、共有トークンが設定されているときだけ作る。
    # トークンが無ければ中継には接続できず、Frame を持たない利用者に探索をさせる理由も無い。
    def self.build(
      settings : Settings,
      frame_hmd : -> Bool,
      version : String = "",
      locator : FrameRelay::Locator = FrameRelay::MdnsLocator.new,
    ) : RoutingRepository
      frame = UdpRepository.new(settings.with_host(settings.frame_host))
      relay = settings.frame_token.empty? ? nil : RelayRepository.new(settings, locator, version)
      relay_connected = relay ? -> { relay.connected? } : nil

      case settings.transport
      in Transport::Websocket
        websocket = WebsocketRepository.new(settings)
        new(settings.destination, websocket, frame, frame_hmd, -> { websocket.connected? }, relay, relay_connected)
      in Transport::Udp
        new(settings.destination, UdpRepository.new(settings), frame, frame_hmd, nil, relay, relay_connected)
      end
    end

    # pc_connected は PC の XSOverlay に届く状態かを返す。
    # UDP では届くかどうかを知る手段が無いため、nil を渡す。
    #
    # relay は Frame の中継へ送るシンクで、relay_connected はそこへ届く状態かを返す。
    # 中継を使わないときは、どちらも nil にする。
    def initialize(
      @destination : Destination,
      @pc : Notify::PostRepository,
      @frame : Notify::PostRepository,
      @frame_hmd : -> Bool,
      @pc_connected : (-> Bool)? = nil,
      @relay : Notify::PostRepository? = nil,
      @relay_connected : (-> Bool)? = nil,
    )
      @route = nil.as(Route?)
    end

    def sink_id : String
      SINK_ID
    end

    # auto では Frame へ UDP で送るシンクを始めない。
    #
    # 始めると Frame の名前を引きに行く。
    # auto は既定値なので、Frame を持たない利用者でも起動のたびに引くことになり、
    # 引けなかったというエラーがログに残る。
    # このシンクは、最初に送るときに自分で開く。
    #
    # 中継のシンクは auto でも始める。
    # 中継は接続を保って使うもので、送るときに開くのでは最初の通知に間に合わない。
    # 中継のシンクがあるのは共有トークンを設定した利用者だけなので、Frame を持たない利用者には影響しない。
    def start : Nil
      @pc.start unless @destination.frame?
      @frame.start if @destination.frame?
      @relay.try(&.start) unless @destination.pc?
    end

    def stop : Nil
      @pc.stop
      @frame.stop
      @relay.try(&.stop)
    end

    def send_message(message : Notify::Message) : Bool
      route = self.route
      report(route)
      case route
      in .pc?        then @pc.send_message(message)
      in .frame_udp? then @frame.send_message(message)
      in .frame_relay?
        # 判断してから送るまでの間に中継が切れることがある。そのときは UDP で送り直す。
        relay = @relay
        (relay && relay.send_message(message)) || @frame.send_message(message)
      end
    end

    # いまの通知を送る先。
    #
    # auto では PC を先に見る。
    # PC の XSOverlay に接続できている利用者は、Frame を使わないか、
    # PC の XSOverlay を映像に重ねて Frame へ送っているかのどちらかであり、
    # どちらも PC へ送れば見える。
    #
    # 接続できていないときに Frame へ送るのは、HMD が Frame のときだけにする。
    # Frame を使っていない間まで送ると、名前を引けない待ちが通知のたびに挟まる。
    #
    # PC へ UDP で送る設定では接続の有無が分からないので、HMD だけで決める。
    #
    # Frame へ送ると決めたら、中継に接続できていれば中継へ、できていなければ UDP で送る。
    def route : Route
      return Route::Pc unless to_frame?
      @relay_connected.try(&.call) ? Route::FrameRelay : Route::FrameUdp
    end

    # PC の XSOverlay に届く状態か。UDP で送る設定では分からないので nil を返す。
    def pc_connected : Bool?
      @pc_connected.try(&.call)
    end

    private def to_frame? : Bool
      case @destination
      in .pc?    then false
      in .frame? then true
      in .auto?
        return false if @pc_connected.try(&.call)
        @frame_hmd.call
      end
    end

    # 送り先が切り替わったときだけログに出す。
    # auto の判断は利用者から見えないため、届かないときに追える手掛かりを残す。
    private def report(route : Route) : Nil
      return if @route == route
      @route = route
      name = case route
             in .pc?          then "PC"
             in .frame_relay? then "Steam Frame（中継）"
             in .frame_udp?   then "Steam Frame（UDP）"
             end
      Log.info { "通知の送り先: #{name} (#{@destination.to_s.downcase})" }
    end
  end
end
