require "./overlaykit"
require "./models"

module Dashboard
  # 画面を描く。
  #
  # 描くだけで状態は持たない。同じ入力からは同じ画面ができる。
  # Frame 版と PC 版が同じものを使う。版ごとの違いは Snapshot の中身（札と行）だけにある。
  #
  # ページは 2 つある。状態のページと、設定のページ（view_settings.cr）である。
  # 描くのと同時に、押せる場所の一覧を返す。押されたときの処理は usecase.cr が行う。
  class View
    WIDTH  = 1024
    HEIGHT =  640
    # PC 版が描く画素の倍率。座標は WIDTH と HEIGHT のまま、縦横 2 倍の画素で描く。
    # 等倍では、ダッシュボードで引き伸ばされた字の輪郭がにじんだ。
    PC_PIXEL_SCALE = 2

    # 色、字の大きさ、部品の形は、ライブラリ（ovr_overlaykit_cr）の既定のテーマから取る。
    # KxFrameControllerManager も同じテーマを使う。SteamVR のダッシュボードでは 2 つのタブが隣に並ぶので、
    # 同じ作者の道具だと分かるようにしている。部品（ボタン、入と切、タブなど）は WIDGETS が描く。
    THEME   = OvrOverlaykit::Theme.default
    WIDGETS = OvrOverlaykit::Widgets.new(THEME)

    BACKGROUND = THEME.roles.background
    PANEL      = THEME.roles.panel
    LINE       = THEME.roles.line
    TEXT       = THEME.roles.text
    MUTED      = THEME.roles.muted
    ACCENT     = THEME.roles.accent
    WARN       = THEME.roles.warn
    # 押せる部品の地。
    BUTTON = THEME.roles.control

    # 中で送れる欄の角の丸み。押せる部品と同じにする。
    CONTROL_RADIUS = THEME.components.control_radius

    MARGIN       = THEME.components.margin
    TITLE_SIZE   = THEME.type.title
    HEADING_SIZE = THEME.type.heading
    BODY_SIZE    = THEME.type.body
    SMALL_SIZE   = THEME.type.small

    CARD_TOP = 84.0
    CARD_H   = 96.0
    CARD_GAP = 16.0

    RECENT_TOP = 220.0
    ROW_H      =  52.0
    ROW_GAP    =   8.0

    # 長い文字列を枠へ収めるとき、ここまでは字を小さくする。それでも収まらなければ末尾を「…」で切る。
    MIN_FIT_RATIO = 0.72
    # 幅へ収めるときに測る字数の上限。
    MAX_FIT_CHARS = 512

    # 通知の出どころの欄の幅。短い文字列ならこの幅を取り、長いアプリ名のときは上限まで広げる。
    LABEL_MIN_W =  74.0
    LABEL_MAX_W = 200.0

    # 文字は translate を通して引く。引くのは画面の枠の文言（版、見出し、通知が無いとき）だけである。
    def initialize(@translate : Proc(String, Hash(String, String), String))
    end

    def t(key : String, vars = {} of String => String) : String
      @translate.call(key, vars)
    end

    # tab は設定のページで開くタブの名前である。無いか、その名前のタブが無ければ、先頭のタブを開く。
    # scroll は、そのタブ（内容のページでは本文）の何枚目を出すか（0 から）、notice は下の帯へ出す文である。
    # detail は、内容のページに出す通知である。
    # inner は、設定のページの「中で送れる欄」の何行目から出すか（0 から）である。
    def render(
      canvas : Canvas, snapshot : Snapshot, page : Page = Page::Status, tab : String? = nil,
      scroll : Int32 = 0, notice : String = "", detail : Row? = nil, inner : Int32 = 0,
    ) : Array(Hit)
      canvas.clear(BACKGROUND)
      @document = nil
      @document_area = nil
      @document_track = nil
      hits = [] of Hit
      # 内容のページは、開いた通知を渡されたときだけ出す。
      if page.detail? && detail
        detail_page(canvas, detail, hits, scroll)
        return hits
      end
      # 設定の項目が無いのに設定のページを頼まれたら、状態のページを出す。戻るボタンしか無い画面になる。
      if page.settings? && !snapshot.settings.empty?
        settings_page(canvas, snapshot, hits, tab, scroll, notice, inner)
      else
        header(canvas, snapshot, hits)
        cards(canvas, snapshot)
        recent(canvas, snapshot, hits)
      end
      hits
    end

    private def color(tone : Tone) : Color
      WIDGETS.color(widget_tone(tone))
    end

    # 画面へ出す内容の良し悪しを、ライブラリの色分けへ割り当てる。
    private def widget_tone(tone : Tone) : OvrOverlaykit::Tone
      case tone
      in .ok?     then OvrOverlaykit::Tone::Ok
      in .warn?   then OvrOverlaykit::Tone::Warn
      in .ng?     then OvrOverlaykit::Tone::Ng
      in .muted?  then OvrOverlaykit::Tone::Muted
      in .accent? then OvrOverlaykit::Tone::Accent
      end
    end

    private def header(canvas : Canvas, snapshot : Snapshot, hits : Array(Hit)) : Nil
      canvas.text(MARGIN, 44.0, "KxNotifyUtils", TITLE_SIZE, TEXT, bold: true)
      right = WIDTH - MARGIN
      unless snapshot.settings.empty?
        header_button(canvas, hits, t("dashboard.settings.open"), ACTION_OPEN_SETTINGS)
        right -= HEADER_BUTTON_W + 16.0
      end
      canvas.text(right, 44.0, t("dashboard.version", {"version" => snapshot.version}), SMALL_SIZE, MUTED, align: Align::Right)
    end

    # 札を横に並べ、幅を等分する。
    private def cards(canvas : Canvas, snapshot : Snapshot) : Nil
      count = snapshot.cards.size
      return if count == 0

      width = (WIDTH - MARGIN * 2 - CARD_GAP * (count - 1)) / count
      snapshot.cards.each_with_index do |card, index|
        card(canvas, MARGIN + (width + CARD_GAP) * index, width, card)
      end
    end

    private def card(canvas : Canvas, x : Float64, width : Float64, card : Card) : Nil
      WIDGETS.panel(canvas, x, CARD_TOP, width, CARD_H)
      canvas.text(x + 18.0, CARD_TOP + 28.0, fit(canvas, card.title, SMALL_SIZE, width - 36.0)[0], SMALL_SIZE, MUTED)
      WIDGETS.status_dot(canvas, x + 24.0, CARD_TOP + 62.0, widget_tone(card.tone))
      text, size = fit(canvas, card.value, BODY_SIZE, width - 36.0 - 22.0)
      canvas.text(x + 40.0, CARD_TOP + 62.0, text, size, TEXT)
    end

    private def recent(canvas : Canvas, snapshot : Snapshot, hits : Array(Hit)) : Nil
      canvas.text(MARGIN, RECENT_TOP, t("dashboard.recent.title"), HEADING_SIZE, TEXT, bold: true)
      unless snapshot.note.empty?
        canvas.text(WIDTH - MARGIN, RECENT_TOP, snapshot.note, SMALL_SIZE, MUTED, align: Align::Right)
      end

      top = RECENT_TOP + 28.0
      if snapshot.rows.empty?
        WIDGETS.panel(canvas, MARGIN, top, WIDTH - MARGIN * 2, ROW_H)
        canvas.text(MARGIN + 18.0, top + ROW_H / 2, t("dashboard.recent.empty"), BODY_SIZE, MUTED)
        return
      end

      rows = snapshot.rows.first(visible_rows(top))
      labels = rows.map { |row| fit(canvas, row.label, SMALL_SIZE, LABEL_MAX_W) }
      # 出どころの欄は、いちばん長いものに合わせる。行ごとに変えると件名の左端が揃わない。
      label_width = labels.max_of { |(text, size)| canvas.text_width(text, size) }.clamp(LABEL_MIN_W, LABEL_MAX_W)
      title_left = MARGIN + 100.0 + label_width + 16.0

      rows.each_with_index do |row, index|
        y = top + index * (ROW_H + ROW_GAP)
        WIDGETS.panel(canvas, MARGIN, y, WIDTH - MARGIN * 2, ROW_H)
        canvas.text(MARGIN + 18.0, y + ROW_H / 2, row.at.to_s("%H:%M"), BODY_SIZE, MUTED)
        label, label_size = labels[index]
        canvas.text(MARGIN + 100.0, y + ROW_H / 2, label, label_size, color(row.label_tone))
        text, size = fit(canvas, single_line(row.title), BODY_SIZE, WIDTH - MARGIN - title_left - 18.0)
        canvas.text(title_left, y + ROW_H / 2, text, size, TEXT)
        # 行のどこを押しても、その通知の内容を開く。
        hits << Hit.new(MARGIN, y, WIDTH - MARGIN * 2, ROW_H, "#{ACTION_ROW_PREFIX}#{row.key}") unless row.key.empty?
      end
    end

    # 件名を一覧の 1 行に出す形にする。改行は空白に替える。全文は内容のページで出す。
    #
    # 見るのは先頭だけにする。枠に入るのは MAX_FIT_CHARS 字よりずっと少ない。
    private def single_line(text : String) : String
      head = text.size > MAX_FIT_CHARS + 1 ? text[0, MAX_FIT_CHARS + 1] : text
      head.includes?('\n') || head.includes?('\r') ? head.split(/\s*[\r\n]+\s*/).reject(&.empty?).join(" ") : head
    end

    # 枠に入り切る行の数。
    private def visible_rows(top : Float64) : Int32
      ((HEIGHT - MARGIN - top + ROW_GAP) / (ROW_H + ROW_GAP)).floor.to_i
    end

    # 文字列を幅へ収める。まず字を小さくし、それでも収まらなければ末尾を「…」で切る。
    private def fit(canvas : Canvas, text : String, size : Float64, width : Float64) : {String, Float64}
      shrunk = size * MIN_FIT_RATIO
      # MAX_FIT_CHARS 字を超える件名は、全体を測らずに切る。枠に入るのはそれよりずっと少ない。
      if text.size <= MAX_FIT_CHARS
        measured = canvas.text_width(text, size)
        return {text, size} if measured <= width

        shrunk = Math.max(size * width / measured, shrunk)
        return {text, shrunk} if canvas.text_width(text, shrunk) <= width
      end

      # 収まる最も長い先頭を二分探索で決める。
      # 件名は PC から届いたもので、長さに上限が無い。
      # 1 字ずつ削って測り直すと、長い件名で描画が主ループを長く止める。
      chars = text.chars.first(MAX_FIT_CHARS)
      low = 0
      high = chars.size
      while low < high
        middle = (low + high + 1) // 2
        if canvas.text_width("#{chars.first(middle).join}…", shrunk) <= width
          low = middle
        else
          high = middle - 1
        end
      end
      return {"#{chars.first(low).join}…", shrunk} if low > 0
      {"…", shrunk}
    end
  end
end

require "./view_settings"
require "./view_detail"
