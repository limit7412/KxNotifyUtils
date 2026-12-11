require "log"
require "./overlaykit"
require "./icon"
require "./models"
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
      # キーボードで打った文字を渡す。項目の名前と、打った文字を受け取る。
      @input : Proc(String, String, Nil) = ->(_key : String, _text : String) { },
      # タブのアイコンの地と印の色を入れ替えるか。プレリリースの版で真にする。
      @icon_inverted : Bool = false,
    )
      @page = Page::Status
      @drawn_page = Page::Status
      # 設定のページで開いているタブの名前。nil なら先頭のタブを開く。
      @tab = nil.as(String?)
      @drawn_tab = nil.as(String?)
      # 開いているタブの何枚目を出しているか。
      @scroll = 0
      @drawn_scroll = 0
      # 中で送れる欄の、何行目から出しているか。欄を送る処理（掴んで送る、惰性、スティック）はライブラリの Scroller が受け持つ。
      @scroller = OvrOverlaykit::Scroller.new(@view.settings_page)
      @drawn_inner = 0
      # キーボードで打っている項目の名前。打っていなければ nil。
      @editing = nil.as(String?)
      # 保存せずに戻ろうとしたことを、いちど知らせたか。知らせたあとにもういちど押すと、変更を捨てて戻る。
      @close_warned = false
      @drawn_notice = ""
      # 内容のページに出している通知。一覧から流れて消えても読み続けられるよう、押したときの内容を持っておく。
      @detail = nil.as(Row?)
      @drawn_detail = nil.as(Row?)
      @hits = [] of Hit
      @drawn = nil.as(Snapshot?)
      # つなぎ直し、SteamVR の終了、タブの作り直しは、ライブラリの DashboardTab が受け持つ。
      @overlay_tab = OvrOverlaykit::DashboardTab.new(@repository, OVERLAY_KEY, @name, WIDTH_M, retry_interval: RETRY_INTERVAL)
      @overlay_tab.on_create = ->(handle : UInt64) { prepare(handle) }
      @overlay_tab.on_lose = -> { forget }
      @next_refresh = Time.instant
      @canvas_failed = false
    end

    def active? : Bool
      @overlay_tab.active?
    end

    # ダッシュボードのアイコンに出る「閉じる」が押されたときに呼ぶ。渡したときだけ「閉じる」のボタンを出す。
    #
    # 呼ぶのは、タブを消して SteamVR との接続を手放したあとである。
    # 「閉じる」は SteamVR が出すボタンで、押すまでにアイコンへポインタを合わせる手順を踏む。
    # 設定画面の「終了」と違い、2 回押しにはしない。
    property on_closed : Proc(Nil)? = nil
    # 「閉じる」で休んでいるか。真を返す間は SteamVR へつなぎに行かない。
    property suspended : Proc(Bool) = -> { false }

    getter page : Page
    getter tab : String?
    getter scroll : Int32

    # 中で送れる欄の、何行目から出しているか。
    def inner : Int32
      @scroller.position
    end

    getter editing : String?
    getter detail : Row?

    # 主ループから繰り返し呼ぶ。
    def tick(now : Time::Instant = Time.instant) : Nil
      return if @canvas_failed
      return if @suspended.call
      # タブを作った拍は、作ったときに描いてあるので、ここで終える。
      had = @overlay_tab.active?
      return unless @overlay_tab.tick(now)
      return unless had

      acted = pointer(now)
      # 惰性で動いている欄は、入力が無い拍でも進める。
      acted = true if @scroller.glide(now)
      if acted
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
      place = {@page, @tab, @scroll}
      # 何かを押したら、惰性で動いている欄は止める。
      @scroller.stop_glide
      perform(action)
      # ページ、タブ、枚のどれかが替わったら、中で送れる欄は先頭へ戻す。替えた先に同じ欄は無い。
      # 保存のように場所を替えない行動では、読んでいる位置を保つ。
      @scroller.reset unless place == {@page, @tab, @scroll}
    end

    private def perform(action : String) : Nil
      # 戻る以外を押したら、保存していないことの知らせを消す。続けて 2 回押したときだけ変更を捨てる。
      warned = @close_warned
      @close_warned = false

      if action.starts_with?(View::ACTION_INNER_PREFIX)
        OvrOverlaykit::Action.parse_inner(action).try { |line| @scroller.position = line }
        return
      end

      case action
      when View::ACTION_OPEN_SETTINGS
        @page = Page::Settings
        @scroll = 0
      when View::ACTION_CLOSE_SETTINGS
        close_settings(warned)
      when View::ACTION_CLOSE_DETAIL
        @page = Page::Status
        @detail = nil
        @scroll = 0
      else
        if action.starts_with?(View::ACTION_TAB_PREFIX)
          @tab = action.lchop(View::ACTION_TAB_PREFIX)
          @scroll = 0
          return
        end
        if action.starts_with?(View::ACTION_SCROLL_PREFIX)
          action.lchop(View::ACTION_SCROLL_PREFIX).to_i?.try { |index| @scroll = Math.max(index, 0) }
          return
        end
        return edit(action.lchop(View::ACTION_EDIT_PREFIX)) if action.starts_with?(View::ACTION_EDIT_PREFIX)
        return open_detail(action.lchop(View::ACTION_ROW_PREFIX)) if action.starts_with?(View::ACTION_ROW_PREFIX)
        return unless action.starts_with?(View::ACTION_SET_PREFIX)

        # 項目の名前に区切りの字が入っていても、向きは必ず末尾にあるので、後ろから分ける。
        key, _, direction = action.lchop(View::ACTION_SET_PREFIX).rpartition(':')
        value = direction.to_i?
        return if key.empty? || value.nil?

        @change.call(key, value.clamp(-1, 1))
      end
    end

    # 一覧の行が押された。その通知の内容のページへ移る。
    #
    # 通知は、いま描いてある画面の行から探す。利用者が見て押した行と同じものを開くためである。
    private def open_detail(key : String) : Nil
      row = (@drawn || @snapshot.call).rows.find { |candidate| !candidate.key.empty? && candidate.key == key }
      return unless row

      @detail = row
      @page = Page::Detail
      @scroll = 0
    end

    # 設定のページから戻る。
    #
    # 保存していない変更があれば、いちどは知らせるだけにする。PC 版の設定ウィンドウが閉じる前に確かめるのと同じである。
    # 知らせたあとにもういちど押されたら、変更を捨てて戻る。
    private def close_settings(warned : Bool) : Nil
      dirty = @snapshot.call.settings_bar.dirty
      if dirty && !warned
        @close_warned = true
        return
      end

      @change.call(SETTINGS_DISCARD, 0) if dirty
      @page = Page::Status
      @scroll = 0
    end

    # 項目の欄を打つために、キーボードを出す。
    #
    # 最初から入れておく文字は、いま描いてある画面の項目から取る。利用者が見て押した値と同じにするためである。
    private def edit(key : String) : Nil
      handle = @overlay_tab.handle
      return unless handle

      setting = (@drawn || @snapshot.call).settings.each.flat_map(&.settings.each).find do |candidate|
        candidate.key == key && !candidate.edit.nil?
      end
      text = setting.try(&.edit)
      return unless setting && text

      if @repository.show_keyboard(handle, setting.label, text, setting.multiline)
        @editing = key
      else
        Log.warn { "キーボードを出せなかった: #{key}" }
      end
    end

    # 押された位置と打たれた文字を読み、処理を行う。何か処理したら真を返す。
    private def pointer(now : Time::Instant) : Bool
      handle = @overlay_tab.handle
      return false unless handle

      acted = false
      input = @repository.input(handle, View::HEIGHT)
      if input.closed && (on_closed = @on_closed)
        Log.info { "ダッシュボードのアイコンから閉じられたため、タブを消す" }
        # 休みが明けたら、間隔を待たずにつなぎ直す。
        release
        on_closed.call
        return true
      end
      if typed = input.typed
        @editing.try { |key| @input.call(key, typed) }
        @editing = nil
        acted = true
      end
      # 完了を押さずに閉じたときは、何も変えない。
      @editing = nil if input.keyboard_closed

      input.pointer.each do |event|
        acted = true if point(event, now)
      end
      # スティックやタッチパッドで送った量は、いま描いてある欄へ渡す。欄が出ていない画面では何も起きない。
      acted = true if @scroller.scroll(input.scroll)
      acted
    end

    # レーザーの動き 1 つを処理する。画面が変わるなら真を返す。
    #
    # 中で送れる欄の上でトリガーを引くと、欄を掴む。掴んでいる間の動きと、離したあとの惰性は Scroller が進める。
    # 掴んでいて離したときは、離した位置のボタンを押さない。欄を送るつもりで動かした先に、たまたまボタンがあるだけである。
    private def point(event : PointerEvent, now : Time::Instant) : Bool
      case event.kind
      in .press?
        @scroller.press(event.x, event.y, now)
      in .move?
        @scroller.move(event.y, now)
      in .leave?
        @scroller.leave
        false
      in .release?
        moved = @scroller.release(event.y, now)
        return moved unless moved.nil?

        hit = @hits.find(&.contains?(event.x, event.y))
        return false unless hit

        act(hit.action)
        true
      end
    end

    def stop : Nil
      release
    end

    # タブを作った直後に、画面を最初の状態へ戻し、操作とアイコンを用意して描く。
    private def prepare(handle : UInt64) : Nil
      @drawn = nil
      @page = Page::Status
      @tab = nil
      @scroll = 0
      @scroller.reset
      @scroller.forget
      @editing = nil
      @close_warned = false
      @detail = nil
      # 押せなくても画面は見られるので、失敗しても先へ進む。
      unless @repository.enable_pointer(handle, View::WIDTH, View::HEIGHT)
        Log.warn { "ダッシュボードをレーザーで操作できるようにできなかった" }
      end
      # 「閉じる」を出せなくても、画面そのものは使える。
      if @on_closed && !@repository.enable_close(handle)
        Log.warn { "ダッシュボードのアイコンに「閉じる」を出せなかった" }
      end
      draw_icon
      draw
    end

    # タブのアイコンを描いて渡す。タブを作るたびに 1 回だけ行う。
    # 渡せなくてもタブは使えるので、失敗しても先へ進む。
    private def draw_icon : Nil
      canvas = @icon_canvas.call
      return unless canvas

      Icon.render(canvas, @icon_inverted)
      unless @repository.set_thumbnail(canvas.rgba, canvas.pixel_width, canvas.pixel_height)
        Log.warn { "ダッシュボードのタブのアイコンを渡せなかった" }
      end
    end

    # 状態が変わっていれば描いて渡す。
    #
    # 見えていない間も渡す。開いた瞬間に古い画面を見せないためである。
    # 状態が変わるのは接続の増減、通知、ページの切り替え、設定の変更のときだけで、変わらない間は何も描かない。
    private def draw : Nil
      handle = @overlay_tab.handle
      return unless handle

      snapshot = @snapshot.call
      notice = @close_warned ? @view.unsaved_notice : ""
      unchanged = snapshot == @drawn && @page == @drawn_page && @tab == @drawn_tab
      same_place = @scroll == @drawn_scroll && @scroller.position == @drawn_inner
      return if unchanged && same_place && notice == @drawn_notice && @detail == @drawn_detail

      canvas = @canvas.call
      unless canvas
        # 描画先を作れない（Frame 版なら libcairo が無い）。繰り返しても変わらないので、以後は何もしない。
        @canvas_failed = true
        release
        return
      end

      hits = @view.render(canvas, snapshot, @page, @tab, @scroll, notice, @detail, @scroller.position)
      # 欄の終わりを越えて頼んだ位置は、実際に出した位置へ合わせる。合わせないと、戻すときに越えた分だけ余計に押すことになる。
      @scroller.sync
      if @repository.set_raw(handle, canvas.rgba, canvas.pixel_width, canvas.pixel_height)
        # 押せる場所は、画面を渡せたときだけ差し替える。
        # 渡せなかった間は前の画面が出たままなので、押された位置もその画面の場所と突き合わせる。
        @hits = hits
        @drawn = snapshot
        @drawn_page = @page
        @drawn_tab = @tab
        @drawn_scroll = @scroll
        @drawn_inner = @scroller.position
        @drawn_notice = notice
        @drawn_detail = @detail
      end
    end

    private def release : Nil
      @overlay_tab.release
    end

    # タブが使えなくなったら、前のタブに合わせて持っていたものを捨てる。
    private def forget : Nil
      @drawn = nil
      @scroller.forget
      @hits.clear
    end
  end
end
