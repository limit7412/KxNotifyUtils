require "log"
require "./canvas"
require "./icon"
require "./models"
require "./overlay_repository"
require "./view"

module Dashboard
  # ダッシュボードのタブを出し、状態が変わったら描き直す。
  #
  # SteamVR が動いていない間は何も出せない。間隔を空けてつなぎ直し、つながったらタブを作る。
  # どこで失敗しても中継は続ける。この画面は見るためのもので、無くても通知は届く。
  #
  # Frame 版と PC 版が同じものを使う。版ごとに違うのは、SteamVR へ出す手段（repository）、
  # 描画先（canvas）、画面へ出す内容（snapshot）の 3 つで、どれも外から渡す。
  class Usecase
    Log = ::Log.for("dashboard")

    OVERLAY_KEY = "kairo.kxnotifyutils.dashboard"
    # タブの幅（メートル）。KxFrameControllerManager と同じ値である。
    WIDTH_M = 2.4_f32

    # SteamVR へつなぎ直す間隔。
    RETRY_INTERVAL = 30.seconds
    # 状態を見て描き直す間隔。
    REFRESH_INTERVAL = 1.second

    def initialize(
      @repository : OverlayRepository,
      @view : View,
      @name : String,
      @canvas : -> Canvas?,
      @snapshot : -> Snapshot,
      # タブのアイコンを描く先を作る。nil を返すと、アイコンは付けない。
      @icon_canvas : -> Canvas? = -> { nil.as(Canvas?) },
    )
      @handle = nil.as(UInt64?)
      @drawn = nil.as(Snapshot?)
      @next_open = Time.instant
      @next_refresh = Time.instant
      @canvas_failed = false
    end

    def active? : Bool
      !@handle.nil?
    end

    # 主ループから繰り返し呼ぶ。
    def tick(now : Time::Instant = Time.instant) : Nil
      return if @canvas_failed
      unless @repository.opened?
        # 接続がこちらの知らないうちに閉じていたら、前の接続で作ったタブはもう無い。
        @handle = nil
        @drawn = nil
        return connect(now)
      end

      if @repository.quit_requested?
        Log.info { "SteamVR が終了するため、ダッシュボードを閉じる" }
        release
        # 終了の途中でつなぎ直すと、SteamVR の終了を待たせる。
        @next_open = now + RETRY_INTERVAL
        return
      end

      return if now < @next_refresh
      @next_refresh = now + REFRESH_INTERVAL
      draw
    end

    def stop : Nil
      release
    end

    private def connect(now : Time::Instant) : Nil
      return if now < @next_open
      @next_open = now + RETRY_INTERVAL
      return unless @repository.open

      handle = @repository.create_dashboard(OVERLAY_KEY, @name, WIDTH_M)
      unless handle
        release
        return
      end
      @handle = handle
      @drawn = nil
      Log.info { "ダッシュボードのタブを作った" }
      draw_icon
      draw
    end

    # タブのアイコンを描いて渡す。タブを作るたびに 1 回だけ行う。
    # 渡せなくてもタブは使えるので、失敗しても先へ進む。
    private def draw_icon : Nil
      canvas = @icon_canvas.call
      return unless canvas

      Icon.render(canvas)
      unless @repository.set_thumbnail(canvas.rgba, canvas.width, canvas.height)
        Log.warn { "ダッシュボードのタブのアイコンを渡せなかった" }
      end
    end

    # 状態が変わっていれば描いて渡す。
    #
    # 見えていない間も渡す。開いた瞬間に古い画面を見せないためである。
    # 状態が変わるのは接続の増減と通知のときだけで、変わらない間は何も描かない。
    private def draw : Nil
      handle = @handle
      return unless handle

      snapshot = @snapshot.call
      return if snapshot == @drawn

      canvas = @canvas.call
      unless canvas
        # 描画先を作れない（Frame 版なら libcairo が無い）。繰り返しても変わらないので、以後は何もしない。
        @canvas_failed = true
        release
        return
      end

      @view.render(canvas, snapshot)
      @drawn = snapshot if @repository.set_raw(handle, canvas.rgba, canvas.width, canvas.height)
    end

    private def release : Nil
      @handle.try { |handle| @repository.destroy(handle) }
      @handle = nil
      @drawn = nil
      @repository.close
    end
  end
end
