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
  # 描画先（canvas）、画面へ出す内容（snapshot）、設定の変え方（change）の 4 つで、どれも外から渡す。
  #
  # レーザーで押された位置は、直前に描いた画面の押せる場所と突き合わせる。
  # ページの行き来はここで済ませ、設定の変更は change へ頼む。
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
      # 設定の変更を頼む。項目の名前と向き（-1、0、1）を受け取る。
      # 変えた結果は、次に snapshot が返す内容へ表れる。
      @change : Proc(String, Int32, Nil) = ->(_key : String, _direction : Int32) { },
    )
      @page = Page::Status
      @drawn_page = Page::Status
      # 設定のページで開いているタブの名前。nil なら先頭のタブを開く。
      @tab = nil.as(String?)
      @drawn_tab = nil.as(String?)
      @hits = [] of Hit
      @handle = nil.as(UInt64?)
      @drawn = nil.as(Snapshot?)
      @next_open = Time.instant
      @next_refresh = Time.instant
      @canvas_failed = false
    end

    def active? : Bool
      !@handle.nil?
    end

    getter page : Page
    getter tab : String?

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

      if pointer(now)
        # 押されたら、次の拍でも描き直す。設定の変更は、この拍を抜けたあとに反映されることがある。
        draw
        @next_refresh = now
        return
      end

      return if now < @next_refresh
      @next_refresh = now + REFRESH_INTERVAL
      draw
    end

    # 押されたときに行うことを、名前から実行する。知らない名前は無視する。
    def act(action : String) : Nil
      case action
      when View::ACTION_OPEN_SETTINGS  then @page = Page::Settings
      when View::ACTION_CLOSE_SETTINGS then @page = Page::Status
      else
        if action.starts_with?(View::ACTION_TAB_PREFIX)
          @tab = action.lchop(View::ACTION_TAB_PREFIX)
          return
        end
        return unless action.starts_with?(View::ACTION_SET_PREFIX)

        # 項目の名前に区切りの字は入れない決まりだが、向きは必ず末尾にあるので、後ろから分ける。
        key, _, direction = action.lchop(View::ACTION_SET_PREFIX).rpartition(':')
        value = direction.to_i?
        return if key.empty? || value.nil?

        @change.call(key, value.clamp(-1, 1))
      end
    end

    # 押された位置を読み、当たった場所の処理を行う。何か処理したら真を返す。
    private def pointer(now : Time::Instant) : Bool
      handle = @handle
      return false unless handle

      acted = false
      @repository.clicks(handle, View::HEIGHT).each do |click|
        hit = @hits.find(&.contains?(click.x, click.y))
        next unless hit

        act(hit.action)
        acted = true
      end
      acted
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
      @page = Page::Status
      @tab = nil
      # 押せなくても画面は見られるので、失敗しても先へ進む。
      unless @repository.enable_pointer(handle, View::WIDTH, View::HEIGHT)
        Log.warn { "ダッシュボードをレーザーで操作できるようにできなかった" }
      end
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
    # 状態が変わるのは接続の増減、通知、ページの切り替え、設定の変更のときだけで、変わらない間は何も描かない。
    private def draw : Nil
      handle = @handle
      return unless handle

      snapshot = @snapshot.call
      return if snapshot == @drawn && @page == @drawn_page && @tab == @drawn_tab

      canvas = @canvas.call
      unless canvas
        # 描画先を作れない（Frame 版なら libcairo が無い）。繰り返しても変わらないので、以後は何もしない。
        @canvas_failed = true
        release
        return
      end

      hits = @view.render(canvas, snapshot, @page, @tab)
      if @repository.set_raw(handle, canvas.rgba, canvas.width, canvas.height)
        # 押せる場所は、画面を渡せたときだけ差し替える。
        # 渡せなかった間は前の画面が出たままなので、押された位置もその画面の場所と突き合わせる。
        @hits = hits
        @drawn = snapshot
        @drawn_page = @page
        @drawn_tab = @tab
      end
    end

    private def release : Nil
      @handle.try { |handle| @repository.destroy(handle) }
      @handle = nil
      @drawn = nil
      @hits.clear
      @repository.close
    end
  end
end
