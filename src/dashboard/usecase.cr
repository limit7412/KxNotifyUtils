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
      # 中で送れる欄の、何行目から出しているか。
      @inner = 0
      @drawn_inner = 0
      # 中で送れる欄をトリガーで掴んでいる間の、掴んだ位置。掴んでいなければ nil。
      @grab = nil.as(Grab?)
      # 文を掴んでいる間の、レーザーの縦の位置の記録（時刻と位置）。離したときの速さを求めるのに使う。
      @trail = [] of {Time::Instant, Float64}
      # 文を掴んで離したあと、欄が惰性で動いている間の様子。動いていなければ nil。
      @glide = nil.as(Glide?)
      # キーボードで打っている項目の名前。打っていなければ nil。
      @editing = nil.as(String?)
      # 保存せずに戻ろうとしたことを、いちど知らせたか。知らせたあとにもういちど押すと、変更を捨てて戻る。
      @close_warned = false
      @drawn_notice = ""
      # 内容のページに出している通知。一覧から流れて消えても読み続けられるよう、押したときの内容を持っておく。
      @detail = nil.as(Row?)
      @drawn_detail = nil.as(Row?)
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
    getter inner : Int32
    getter editing : String?
    getter detail : Row?

    # 主ループから繰り返し呼ぶ。
    def tick(now : Time::Instant = Time.instant) : Nil
      return if @canvas_failed
      return if @suspended.call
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

      acted = pointer(now)
      # 惰性で動いている欄は、入力が無い拍でも進める。
      acted = true if glide(now)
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
      @glide = nil
      perform(action)
      # ページ、タブ、枚のどれかが替わったら、中で送れる欄は先頭へ戻す。替えた先に同じ欄は無い。
      # 保存のように場所を替えない行動では、読んでいる位置を保つ。
      @inner = 0 unless place == {@page, @tab, @scroll}
    end

    private def perform(action : String) : Nil
      # 戻る以外を押したら、保存していないことの知らせを消す。続けて 2 回押したときだけ変更を捨てる。
      warned = @close_warned
      @close_warned = false

      if action.starts_with?(View::ACTION_INNER_PREFIX)
        action.lchop(View::ACTION_INNER_PREFIX).to_i?.try { |line| @inner = Math.max(line, 0) }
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
      handle = @handle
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
      handle = @handle
      return false unless handle

      acted = false
      input = @repository.input(handle, View::HEIGHT)
      if input.closed && (on_closed = @on_closed)
        Log.info { "ダッシュボードのアイコンから閉じられたため、タブを消す" }
        release
        # 休みが明けたら、間隔を待たずにつなぎ直す。
        @next_open = now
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
      acted = true if scroll_document(input.scroll)
      acted
    end

    # 中で送れる欄を掴んだときの、レーザーの縦の位置と、そのとき出していた最初の行。
    #
    # offset は、つまみを掴んだときだけ持つ。つまみの上端から、掴んだ位置までの距離である。
    # nil なら、欄の文を掴んでいる。
    private record Grab, y : Float64, inner : Int32, offset : Float64? = nil

    # 文を掴んで離したあと、欄が惰性で動いている間の様子。
    #
    # position は出す最初の行を小数で表したもの、velocity は 1 秒に進む行数（正は先へ）、at は最後に進めた時刻である。
    private record Glide, position : Float64, velocity : Float64, at : Time::Instant

    # 惰性の速さが元の約 37%（1/e）へ落ちるまでの秒数。離したあとに進む行数は、離したときの速さにこの値を掛けたものになる。
    GLIDE_TAU = 0.35
    # 離したときの速さがこれに満たなければ、惰性で動かさない（行/秒）。ゆっくり動かして止めた位置を保つためである。
    GLIDE_START = 4.0
    # 惰性の速さがこれを下回ったら止める（行/秒）。
    GLIDE_STOP = 1.5
    # 惰性の速さの上限（行/秒）。レーザーが跳ねたときに、欄の端まで飛ばさない。
    GLIDE_MAX = 80.0
    # 離したときの速さを測る長さ。離す直前の、この長さの間の動きから求める。
    GLIDE_WINDOW = 120.milliseconds

    # レーザーの動き 1 つを処理する。画面が変わるなら真を返す。
    #
    # 中で送れる欄の文の上でトリガーを引くと、欄を掴む。掴んでいる間は、レーザーを動かした分だけ欄を送る。
    # 掴んだまま欄の外へ動かしても、離すまでは送り続ける。タブの外へ出たら手放す。
    # 掴んでいて離したときは、離した位置のボタンを押さない。欄を送るつもりで動かした先に、たまたまボタンがあるだけである。
    #
    # 文を掴んで、動かしながら離すと、欄は惰性で動き続ける。つまみを掴んだときは、離した位置で止まる。
    # つまみは位置を直に決める操作で、離したあとに動くと、決めた位置からずれる。
    private def point(event : PointerEvent, now : Time::Instant) : Bool
      case event.kind
      in .press?
        # 惰性で動いている欄は、トリガーを引いたところで止める。
        @glide = nil
        grab(event, now)
      in .move?
        track(event.y, now) if @grab.try(&.offset.nil?)
        drag(event.y)
      in .leave?
        @grab = nil
        false
      in .release?
        if grab = @grab
          moved = drag(event.y)
          @glide = glide_from(grab, event.y, now) unless grab.offset
          @grab = nil
          return moved
        end
        hit = @hits.find(&.contains?(event.x, event.y))
        return false unless hit

        act(hit.action)
        true
      end
    end

    # 文を掴んでいる間の、レーザーの位置を記録する。速さを測る長さより古い記録は捨てる。
    private def track(y : Float64, now : Time::Instant) : Nil
      @trail.reject! { |sample| now - sample[0] > GLIDE_WINDOW }
      @trail << {now, y}
    end

    # トリガーを引いた位置にあるものを掴む。画面が変わるなら真を返す。
    #
    # つまみの上なら、つまみの中の掴んだ位置を保ったまま動かす。
    # 溝の、つまみの無いところなら、つまみの中央をそこへ合わせてから掴む。デスクトップのスクロールバーと同じである。
    private def grab(event : PointerEvent, now : Time::Instant) : Bool
      @grab = nil
      track = @view.document_track
      if track && track.contains?(event.x, event.y)
        on_thumb = track.thumb?(event.y)
        @grab = Grab.new(event.y, @inner, on_thumb ? event.y - track.thumb_y : track.thumb_h / 2)
        return on_thumb ? false : drag(event.y)
      end

      area = @view.document_area
      if area && area.contains?(event.x, event.y)
        @grab = Grab.new(event.y, @inner)
        @trail.clear
        @trail << {now, event.y}
      end
      false
    end

    # 掴んだ位置からレーザーを動かした分だけ、中で送れる欄を送る。位置が変わったら真を返す。
    private def drag(y : Float64) : Bool
      grab = @grab
      return false unless grab
      document = @view.document
      unless document
        # 掴んでいる間に、欄の無い画面へ替わった。
        @grab = nil
        return false
      end

      target = grab.offset ? thumb_target(grab, y, document) : text_target(grab, y, document)
      return false if target.nil? || target == @inner

      @inner = target
      true
    end

    # 文を掴んでいるときに、出す最初の行を求める。
    #
    # 送る量は、掴んだときの位置から数える。前の拍からの差を足していくと、1 行に満たない動きが切り捨てられ、
    # ゆっくり動かしたときに欄が動かない。
    # 上へ動かすと文も上へ動き、先の行が出る。スマートフォンの画面を指で送るのと同じ向きである。
    private def text_target(grab : Grab, y : Float64, document : View::DocumentState) : Int32?
      text_position(grab, y, document).try(&.round.to_i)
    end

    # 文を掴んでいるときの、出す最初の行を小数で求める。欄の範囲へ収めて返す。
    private def text_position(grab : Grab, y : Float64, document : View::DocumentState) : Float64?
      area = @view.document_area
      return nil unless area

      (grab.inner + (grab.y - y) / area.line_h).clamp(0.0, document.last.to_f)
    end

    # つまみを掴んでいるときに、出す最初の行を求める。
    #
    # つまみの上端が溝のどこにあるかを、全体のうちの位置へ直す。文を掴むときと違い、下へ動かすと先の行が出る。
    private def thumb_target(grab : Grab, y : Float64, document : View::DocumentState) : Int32?
      track = @view.document_track
      offset = grab.offset
      return nil unless track && offset

      range = track.h - track.thumb_h
      return nil unless range > 0

      top = (y - offset - track.y).clamp(0.0, range)
      (top / range * document.last).round.to_i
    end

    # 文を掴んで離したときの速さから、惰性の動きを作る。動かさないなら nil を返す。
    #
    # 速さは、離す直前の短い間に動いた距離を、その間の時間で割って求める。
    # 動かしたあとに止めてから離すと、止めていた時間のぶん速さが落ち、惰性は付かない。
    private def glide_from(grab : Grab, y : Float64, now : Time::Instant) : Glide?
      document = @view.document
      area = @view.document_area
      return nil unless document && area && document.last > 0

      since = @trail.find { |sample| now - sample[0] <= GLIDE_WINDOW }
      @trail.clear
      return nil unless since

      seconds = (now - since[0]).total_seconds
      return nil unless seconds > 0

      velocity = ((since[1] - y) / area.line_h / seconds).clamp(-GLIDE_MAX, GLIDE_MAX)
      return nil if velocity.abs < GLIDE_START

      position = text_position(grab, y, document)
      position ? Glide.new(position, velocity, now) : nil
    end

    # 惰性で動いている欄を、前に進めてからの時間のぶん進める。出す行が変わったら真を返す。
    #
    # 速さは時間とともに一定の割合で落とす。進む距離は、その速さを時間で積み上げたものである。
    # 拍の間隔が揃っていなくても、同じ時間が経てば同じ位置になる。
    # 欄の端へ着くか、速さが落ちきったら止める。
    private def glide(now : Time::Instant) : Bool
      glide = @glide
      return false unless glide
      document = @view.document
      unless document
        @glide = nil
        return false
      end

      seconds = (now - glide.at).total_seconds
      return false unless seconds > 0

      decay = Math.exp(-seconds / GLIDE_TAU)
      last = document.last.to_f
      position = (glide.position + glide.velocity * GLIDE_TAU * (1.0 - decay)).clamp(0.0, last)
      velocity = glide.velocity * decay
      stopped = velocity.abs < GLIDE_STOP || position <= 0.0 || position >= last
      @glide = stopped ? nil : Glide.new(position, velocity, now)

      target = position.round.to_i
      return false if target == @inner

      @inner = target
      true
    end

    # スティックで 1 刻み送ったときに動かす行数。
    SCROLL_LINES = 3

    # スティックやタッチパッドで送った量だけ、中で送れる欄を送る。位置が変わったら真を返す。
    #
    # 送る先は、いま描いてある画面の欄である。欄が出ていない画面では何もしない。
    private def scroll_document(amount : Float64) : Bool
      return false if amount.zero?
      document = @view.document
      return false unless document

      # 正は上へ送る向きなので、出す行は前へ戻る。1 刻みに満たない量でも、1 行は動かす。
      lines = (amount.abs * SCROLL_LINES).round.to_i.clamp(1, document.last + 1)
      target = (amount > 0 ? @inner - lines : @inner + lines).clamp(0, document.last)
      # スティックで送ったら、惰性で動いている欄は止める。2 つの動きが重なると、どこまで送ったかが分からなくなる。
      @glide = nil
      return false if target == @inner

      @inner = target
      true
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
      @scroll = 0
      @inner = 0
      @grab = nil
      @glide = nil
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
      Log.info { "ダッシュボードのタブを作った" }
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
      handle = @handle
      return unless handle

      snapshot = @snapshot.call
      notice = @close_warned ? @view.unsaved_notice : ""
      unchanged = snapshot == @drawn && @page == @drawn_page && @tab == @drawn_tab
      same_place = @scroll == @drawn_scroll && @inner == @drawn_inner
      return if unchanged && same_place && notice == @drawn_notice && @detail == @drawn_detail

      canvas = @canvas.call
      unless canvas
        # 描画先を作れない（Frame 版なら libcairo が無い）。繰り返しても変わらないので、以後は何もしない。
        @canvas_failed = true
        release
        return
      end

      hits = @view.render(canvas, snapshot, @page, @tab, @scroll, notice, @detail, @inner)
      # 欄の終わりを越えて頼んだ位置は、実際に出した位置へ合わせる。合わせないと、戻すときに越えた分だけ余計に押すことになる。
      @inner = @view.document.try(&.first) || 0
      if @repository.set_raw(handle, canvas.rgba, canvas.pixel_width, canvas.pixel_height)
        # 押せる場所は、画面を渡せたときだけ差し替える。
        # 渡せなかった間は前の画面が出たままなので、押された位置もその画面の場所と突き合わせる。
        @hits = hits
        @drawn = snapshot
        @drawn_page = @page
        @drawn_tab = @tab
        @drawn_scroll = @scroll
        @drawn_inner = @inner
        @drawn_notice = notice
        @drawn_detail = @detail
      end
    end

    private def release : Nil
      @handle.try { |handle| @repository.destroy(handle) }
      @handle = nil
      @drawn = nil
      @grab = nil
      @glide = nil
      @hits.clear
      @repository.close
    end
  end
end
