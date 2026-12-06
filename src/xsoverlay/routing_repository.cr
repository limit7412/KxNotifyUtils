require "log"
require "../notify/models"
require "../notify/repository"
require "./models"
require "./udp_repository"
require "./websocket_repository"

module XSOverlay
  # 通知ごとに、PC の XSOverlay と Steam Frame の XSOverlay のどちらへ送るかを決めるシンク実装。
  #
  # 送り先は 1 つに決める。
  # PC と Frame の両方で XSOverlay が動く構成があり、両方へ送ると同じ通知が二重に見える。
  #
  # Frame へは UDP で送る。Frame の XSOverlay は WebSocket を 127.0.0.1 でしか待ち受けず、
  # PC から届くのは UDP だけだからである。
  class RoutingRepository < Notify::PostRepository
    Log = ::Log.for("xsoverlay")

    # 設定から PC 宛てと Frame 宛てのシンクを作って組み立てる。
    #
    # frame_hmd は、いま使っている HMD が Steam Frame かを返す。
    def self.build(settings : Settings, frame_hmd : -> Bool) : RoutingRepository
      frame = UdpRepository.new(settings.with_host(settings.frame_host))

      case settings.transport
      in Transport::Websocket
        websocket = WebsocketRepository.new(settings)
        new(settings.destination, websocket, frame, frame_hmd, -> { websocket.connected? })
      in Transport::Udp
        new(settings.destination, UdpRepository.new(settings), frame, frame_hmd)
      end
    end

    # pc_connected は PC の XSOverlay に届く状態かを返す。
    # UDP では届くかどうかを知る手段が無いため、nil を渡す。
    def initialize(
      @destination : Destination,
      @pc : Notify::PostRepository,
      @frame : Notify::PostRepository,
      @frame_hmd : -> Bool,
      @pc_connected : (-> Bool)? = nil,
    )
      @to_frame = nil.as(Bool?)
    end

    def sink_id : String
      SINK_ID
    end

    # auto では Frame 宛てのシンクを始めない。
    #
    # 始めると Frame の名前を引きに行く。
    # auto は既定値なので、Frame を持たない利用者でも起動のたびに引くことになり、
    # 引けなかったというエラーがログに残る。
    # Frame 宛てのシンクは、最初に送るときに自分で開く。
    def start : Nil
      @pc.start unless @destination.frame?
      @frame.start if @destination.frame?
    end

    def stop : Nil
      @pc.stop
      @frame.stop
    end

    def send_message(message : Notify::Message) : Bool
      to_frame = to_frame?
      report(to_frame)
      (to_frame ? @frame : @pc).send_message(message)
    end

    # いまの通知を Frame へ送るか。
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
    def to_frame? : Bool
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
    private def report(to_frame : Bool) : Nil
      return if @to_frame == to_frame
      @to_frame = to_frame
      Log.info { "通知の送り先: #{to_frame ? "Steam Frame" : "PC"} (#{@destination.to_s.downcase})" }
    end
  end
end
