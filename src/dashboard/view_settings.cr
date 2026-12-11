require "./overlaykit"
require "./models"

module Dashboard
  # 設定のページと、ページを行き来するボタン。View の続きである。
  #
  # 構成は PC 版の設定ウィンドウに合わせてある。上にタブが並び、タブの中は見出しで項目をまとめ、
  # 下の帯に保存のボタンを置く。1 画面に収まらないタブは、下の帯のボタンで送る。
  # 何を並べるかは版ごとに決める（frame/dashboard_settings.cr、pc_settings.cr）。
  # ここは並べ方と押せる場所だけを決める。
  class View
    # 押されたときに行うことの名前。usecase.cr がこの名前を見て処理する。
    ACTION_OPEN_SETTINGS  = "settings.open"
    ACTION_CLOSE_SETTINGS = "settings.close"
    # 設定の操作は "set:<行の名前>:<向き>" の形にする。向きは -1（前、減らす）、0（切り替え、押す）、1（次、増やす）。
    ACTION_SET_PREFIX = "set:"
    # タブを切り替える行動は "tab:<タブの名前>" の形にする。
    ACTION_TAB_PREFIX = "tab:"
    # キーボードを出す行動は "edit:<行の名前>" の形にする。
    ACTION_EDIT_PREFIX = "edit:"
    # タブの中を送る行動は "scroll:<何枚目か>" の形にする。0 から数える。
    ACTION_SCROLL_PREFIX = "scroll:"
    # 中で送れる欄を送る行動は "inner:<何行目から出すか>" の形にする。0 から数える。
    ACTION_INNER_PREFIX = "inner:"

    HEADER_BUTTON_W = 132.0
    HEADER_BUTTON_H =  40.0

    TAB_TOP = 80.0
    TAB_H   = 42.0
    TAB_GAP =  6.0
    # タブの名前の左右に取る余白。
    TAB_PAD = 10.0

    SETTING_TOP = 134.0
    SETTING_H   =  46.0
    SETTING_GAP =   6.0
    # 見出しの行の高さ。
    HEADING_H = 34.0
    # 説明の文の 1 行の高さと、上下の余白。
    NOTE_LINE_H = 24.0
    NOTE_PAD    =  4.0
    # 中で送れる欄。文の上下左右の余白、右端に置く送りのボタンの幅と高さ、欄に最低限出す行数。
    DOCUMENT_PAD       = 10.0
    DOCUMENT_BAR_W     = 48.0
    DOCUMENT_BUTTON_H  = 44.0
    DOCUMENT_MIN_LINES =    5
    # つまみの高さの下限。
    DOCUMENT_THUMB_MIN = 24.0
    # 入と切の表示の幅。
    TOGGLE_W = 104.0
    # 値を前後へ動かすボタンの幅と、その間に出す値の幅。候補は文言が長いので広く取る。
    ARROW_W        =  56.0
    VALUE_W        = 132.0
    CHOICE_VALUE_W = 300.0
    CONTROL_H      =  38.0
    # 文字を打つ欄の幅。上書きの行は、チェックの分だけ狭くする。
    TEXT_W          = 440.0
    OPTIONAL_TEXT_W = 300.0
    OPTIONAL_PILL_W =  84.0

    # 下の帯。
    FOOTER_H     = 44.0
    FOOTER_GAP   =  8.0
    FOOTER_TOP   = HEIGHT - MARGIN - FOOTER_H
    PAGER_W      = 52.0
    PAGER_TEXT_W = 64.0

    def self.set_action(key : String, direction : Int32) : String
      "#{ACTION_SET_PREFIX}#{key}:#{direction}"
    end

    # 保存していない変更があるのに戻ろうとしたときに、下の帯へ出す文。
    def unsaved_notice : String
      t("dashboard.settings.unsaved_close")
    end

    # タブの中が何枚に分かれるか。tab の決め方は render と同じである。
    def sheet_count(canvas : Canvas, snapshot : Snapshot, tab : String? = nil) : Int32
      tabs = snapshot.settings
      current = tabs.find { |candidate| candidate.key == tab } || tabs.first?
      current ? paginate(canvas, current.settings).size : 0
    end

    # 見出しの右端に置くボタン。
    private def header_button(canvas : Canvas, hits : Array(Hit), label : String, action : String) : Nil
      x = WIDTH - MARGIN - HEADER_BUTTON_W
      y = 44.0 - HEADER_BUTTON_H / 2
      button(canvas, x, y, HEADER_BUTTON_W, HEADER_BUTTON_H, enabled: true)
      text, size = fit(canvas, label, BODY_SIZE, HEADER_BUTTON_W - 20.0)
      canvas.text(x + HEADER_BUTTON_W / 2, 44.0, text, size, TEXT, align: Align::Center)
      hits << Hit.new(x, y, HEADER_BUTTON_W, HEADER_BUTTON_H, action)
    end

    # 押せるボタンの地と縁。押せるものは縁を強調の色にし、押せないものは線の色へ落とす。
    # filled は、今押すべきボタンを強調の色で塗る。上に載せる文字は背景の色にする。
    private def button(
      canvas : Canvas, x : Float64, y : Float64, width : Float64, height : Float64, enabled : Bool, filled : Bool = false,
    ) : Nil
      canvas.fill_rect(x, y, width, height, filled ? ACCENT : BUTTON, radius: CONTROL_RADIUS)
      canvas.stroke_rect(x, y, width, height, enabled ? ACCENT : LINE, radius: CONTROL_RADIUS, line: CONTROL_BORDER)
    end

    private def settings_page(
      canvas : Canvas, snapshot : Snapshot, hits : Array(Hit), tab : String?, scroll : Int32, notice : String,
      inner : Int32 = 0,
    ) : Nil
      canvas.text(MARGIN, 44.0, t("dashboard.settings.title"), TITLE_SIZE, TEXT, bold: true)
      header_button(canvas, hits, t("dashboard.settings.close"), ACTION_CLOSE_SETTINGS)

      tabs = snapshot.settings
      current = tabs.find { |candidate| candidate.key == tab } || tabs.first
      tab_row(canvas, hits, tabs, current)

      sheets = paginate(canvas, current.settings)
      index = scroll.clamp(0, Math.max(sheets.size - 1, 0))
      y = SETTING_TOP
      (sheets[index]? || [] of Placed).each do |placed|
        setting = placed.setting
        case setting.kind
        when .heading?
          canvas.text(MARGIN + 4.0, y + HEADING_H / 2 + 4.0, setting.label, SMALL_SIZE, MUTED, bold: true)
        when .note?
          placed.lines.each_with_index do |line, number|
            canvas.text(MARGIN + 4.0, y + NOTE_PAD + NOTE_LINE_H * (number + 0.5), line, SMALL_SIZE, MUTED)
          end
        when .document?
          document(canvas, hits, placed, y, inner)
        else
          setting_row(canvas, hits, setting, y)
        end
        y += placed.height + SETTING_GAP
      end

      footer(canvas, hits, snapshot.settings_bar, index, sheets.size, notice)
    end

    # 置き場所を決めた 1 行。lines は、説明の文を折り返した結果である。
    private record Placed, setting : Setting, height : Float64, lines : Array(String)

    # 行を、1 画面に収まる枚数へ分ける。
    #
    # 見出しは、続く行と同じ枚へ置く。見出しだけが枚の最後に残ると、何の見出しか分からない。
    private def paginate(canvas : Canvas, settings : Array(Setting)) : Array(Array(Placed))
      limit = FOOTER_TOP - FOOTER_GAP
      sheets = [[] of Placed]
      y = SETTING_TOP
      settings.each_with_index do |setting, position|
        if setting.kind.note?
          # 長い文は、枚をまたいで続ける。1 枚に収まらない文（ライセンスの表記）も、すべての行を出す。
          lines = wrap(canvas, setting.label, SMALL_SIZE, WIDTH - MARGIN * 2 - 8.0)
          until lines.empty?
            room = ((limit - y - NOTE_PAD * 2) / NOTE_LINE_H).floor.to_i
            if room < 1 && !sheets.last.empty?
              sheets << [] of Placed
              y = SETTING_TOP
              next
            end
            taken = lines.first(Math.max(room, 1))
            lines = lines.skip(taken.size)
            placed = Placed.new(setting, taken.size * NOTE_LINE_H + NOTE_PAD * 2, taken)
            sheets.last << placed
            y += placed.height + SETTING_GAP
          end
          next
        end

        if setting.kind.document?
          # 欄は、枚の残りの高さをすべて使う。最低限の行数が入らなければ、次の枚へ送る。
          least = DOCUMENT_MIN_LINES * NOTE_LINE_H + DOCUMENT_PAD * 2
          if limit - y < least && !sheets.last.empty?
            sheets << [] of Placed
            y = SETTING_TOP
          end
          height = Math.max(limit - y, least)
          lines = wrap(canvas, setting.label, SMALL_SIZE, WIDTH - MARGIN * 2 - DOCUMENT_BAR_W - DOCUMENT_PAD * 3)
          sheets.last << Placed.new(setting, height, lines)
          y += height + SETTING_GAP
          next
        end

        placed = place(canvas, setting)
        needed = placed.height
        if setting.kind.heading?
          # 続く行が中で送れる欄なら、欄に最低限要る高さまで見る。
          following = settings[position + 1]?.try(&.kind.document?) ? DOCUMENT_MIN_LINES * NOTE_LINE_H + DOCUMENT_PAD * 2 : SETTING_H
          needed += SETTING_GAP + following
        end
        if y + needed > limit && !sheets.last.empty?
          sheets << [] of Placed
          y = SETTING_TOP
        end
        sheets.last << placed
        y += placed.height + SETTING_GAP
      end
      sheets
    end

    private def place(canvas : Canvas, setting : Setting) : Placed
      case setting.kind
      when .heading? then Placed.new(setting, HEADING_H, [] of String)
      else
        Placed.new(setting, SETTING_H, [] of String)
      end
    end

    # 直前の render で描いた、中で送れる欄の様子。欄を描かなかったときは nil である。
    #
    # first は実際に出した最初の行（0 から）、last は first に取れる最大の値である。
    # 画面の進め方（usecase.cr）は、頼んだ位置を first へ合わせ直し、スティックで送る量をこの範囲に収める。
    record DocumentState, first : Int32, last : Int32
    getter document : DocumentState?

    # 直前の render で描いた、中で送れる欄の文の範囲。欄を描かなかったときは nil である。
    #
    # トリガーで掴んで送れる範囲を表す。右端の送るボタンとつまみの列は入れない。そこは押す場所である。
    # line_h は 1 行の高さで、掴んで動かした距離を行数へ直すのに使う。
    record DocumentArea, x : Float64, y : Float64, w : Float64, h : Float64, line_h : Float64 do
      def contains?(px : Float64, py : Float64) : Bool
        px >= x && px < x + w && py >= y && py < y + h
      end
    end
    getter document_area : DocumentArea?

    # 直前の render で描いた、中で送れる欄のつまみが動く溝。つまみを描かなかったときは nil である。
    #
    # トリガーでつまみを掴める範囲を表す。見た目の溝は細いが、掴める幅は送るボタンと同じ列の幅に取る。
    # レーザーで細い溝を狙わせないためである。thumb_y と thumb_h は、つまみの上端と高さである。
    record DocumentTrack, x : Float64, y : Float64, w : Float64, h : Float64, thumb_y : Float64, thumb_h : Float64 do
      def contains?(px : Float64, py : Float64) : Bool
        px >= x && px < x + w && py >= y && py < y + h
      end

      # つまみの上にあるか。
      def thumb?(py : Float64) : Bool
        py >= thumb_y && py < thumb_y + thumb_h
      end
    end
    getter document_track : DocumentTrack?

    # 中で送れる欄。枠の中に文を行の単位で出し、右端のボタンで送る。
    #
    # 送る単位は行にする。行の途中で切れた字を描かずに済み、枠の外を切り落とす機能が Canvas に要らない。
    # ボタンは 1 回で、見えている行数より 1 行少なく送る。前の画面の最後の行が残り、続きを見失わない。
    private def document(canvas : Canvas, hits : Array(Hit), placed : Placed, y : Float64, inner : Int32) : Nil
      width = WIDTH - MARGIN * 2
      height = placed.height
      canvas.fill_rect(MARGIN, y, width, height, PANEL, radius: CONTROL_RADIUS)
      canvas.stroke_rect(MARGIN, y, width, height, LINE, radius: CONTROL_RADIUS, line: 1.0)

      visible = Math.max(((height - DOCUMENT_PAD * 2) / NOTE_LINE_H).floor.to_i, 1)
      last = Math.max(placed.lines.size - visible, 0)
      first = inner.clamp(0, last)
      @document = DocumentState.new(first, last)
      @document_area = DocumentArea.new(MARGIN, y, width - DOCUMENT_BAR_W - DOCUMENT_PAD, height, NOTE_LINE_H)
      placed.lines[first, visible].each_with_index do |line, number|
        canvas.text(MARGIN + DOCUMENT_PAD + 4.0, y + DOCUMENT_PAD + NOTE_LINE_H * (number + 0.5), line, SMALL_SIZE, TEXT)
      end
      return if last.zero?

      bar_x = MARGIN + width - DOCUMENT_BAR_W - 4.0
      step = Math.max(visible - 1, 1)
      document_button(canvas, hits, bar_x, y + 4.0, "▲", first > 0 ? Math.max(first - step, 0) : nil)
      document_button(canvas, hits, bar_x, y + height - 4.0 - DOCUMENT_BUTTON_H, "▼", first < last ? Math.min(first + step, last) : nil)

      # つまみ。全体のうち、いま見えている範囲を表す。押しても何も起きないが、トリガーで掴んで動かせる。
      track_top = y + 4.0 + DOCUMENT_BUTTON_H + 6.0
      track_h = height - (4.0 + DOCUMENT_BUTTON_H + 6.0) * 2
      return if track_h < DOCUMENT_THUMB_MIN

      track_x = bar_x + DOCUMENT_BAR_W / 2 - 3.0
      canvas.fill_rect(track_x, track_top, 6.0, track_h, BUTTON, radius: 3.0)
      thumb_h = Math.max(track_h * visible / placed.lines.size, DOCUMENT_THUMB_MIN)
      thumb_top = track_top + (track_h - thumb_h) * first / last
      canvas.fill_rect(track_x, thumb_top, 6.0, thumb_h, ACCENT, radius: 3.0)
      @document_track = DocumentTrack.new(bar_x, track_top, DOCUMENT_BAR_W, track_h, thumb_top, thumb_h)
    end

    private def document_button(canvas : Canvas, hits : Array(Hit), x : Float64, y : Float64, label : String, target : Int32?) : Nil
      canvas.fill_rect(x, y, DOCUMENT_BAR_W, DOCUMENT_BUTTON_H, BUTTON, radius: CONTROL_RADIUS)
      canvas.text(x + DOCUMENT_BAR_W / 2, y + DOCUMENT_BUTTON_H / 2, label, SMALL_SIZE, target ? ACCENT : MUTED, bold: true, align: Align::Center)
      hits << Hit.new(x, y, DOCUMENT_BAR_W, DOCUMENT_BUTTON_H, "#{ACTION_INNER_PREFIX}#{target}") if target
    end

    # 文を幅に収まる行へ折り返す。改行があれば、そこでも分ける。
    #
    # 字の単位で折る。日本語は語の区切りに空白が無く、英語も 1 行が短いので、語の途中で折れても読める。
    # bold には、描くときと同じ太さを渡す。太字は英字の幅が広く、通常の太さで測ると右端からはみ出す。
    private def wrap(canvas : Canvas, text : String, size : Float64, width : Float64, bold : Bool = false) : Array(String)
      lines = [] of String
      text.each_line do |paragraph|
        chars = paragraph.chars
        if chars.empty?
          lines << ""
          next
        end
        start = 0
        while start < chars.size
          count = wrap_count(canvas, chars, start, size, width, bold)
          lines << chars[start, count].join
          start += count
        end
      end
      lines
    end

    # 最初に試す 1 行の字数。
    WRAP_PROBE = 32

    # chars の start から、幅に収まる最も長い字数を返す。1 字も収まらなくても 1 を返す。
    #
    # 測るのは 1 行に入る程度の字数だけにする。残りの全文を上限に探すと、改行の無い長い本文で、
    # 行ごとに全文を測り直すことになり、長さの二乗の時間がかかる。
    # 収まる間は試す字数を倍にし、収まらなくなったところで、その間を二分探索する。
    private def wrap_count(canvas : Canvas, chars : Array(Char), start : Int32, size : Float64, width : Float64, bold : Bool = false) : Int32
      remaining = chars.size - start
      fits = ->(count : Int32) { canvas.text_width(chars[start, count].join, size, bold: bold) <= width }

      low = 1
      high = Math.min(WRAP_PROBE, remaining)
      while fits.call(high)
        return remaining if high == remaining
        low = high
        high = Math.min(high * 2, remaining)
      end

      # low は収まる（1 は収まるものとして扱う）。high は収まらない。
      while high - low > 1
        middle = (low + high) // 2
        if fits.call(middle)
          low = middle
        else
          high = middle
        end
      end
      low
    end

    # タブを横に並べる。PC 版の設定ウィンドウのタブと同じ順に並ぶ。
    #
    # 幅は名前の長さに合わせて配る。等分すると、タブが多いときに長い名前だけが切れる。
    # 並べて余った幅は均等に足し、足りないときは同じ割合で縮める。
    private def tab_row(canvas : Canvas, hits : Array(Hit), tabs : Array(SettingsTab), current : SettingsTab) : Nil
      available = WIDTH - MARGIN * 2 - TAB_GAP * (tabs.size - 1)
      natural = tabs.map { |tab| canvas.text_width(tab.label, SMALL_SIZE, bold: true) + TAB_PAD * 2 }
      total = natural.sum
      # 足りないときは、名前の左右の余白も詰める。
      pad = total <= available ? 10.0 : 4.0
      widths = if total <= available
                 extra = (available - total) / tabs.size
                 natural.map(&.+(extra))
               else
                 natural.map(&.*(available / total))
               end

      x = MARGIN
      tabs.each_with_index do |tab, index|
        width = widths[index]
        selected = tab.key == current.key
        canvas.fill_rect(x, TAB_TOP, width, TAB_H, selected ? ACCENT : PANEL, radius: TAB_RADIUS)
        text, size = fit(canvas, tab.label, SMALL_SIZE, width - pad)
        canvas.text(x + width / 2, TAB_TOP + TAB_H / 2, text, size, selected ? BACKGROUND : TEXT, bold: selected, align: Align::Center)
        hits << Hit.new(x, TAB_TOP, width, TAB_H, "#{ACTION_TAB_PREFIX}#{tab.key}")
        x += width + TAB_GAP
      end
    end

    # 下の帯。左に枚を送るボタン、右に保存などのボタン、その間に文を出す。
    #
    # notice は画面の側が出す文（保存せずに戻ろうとしたとき）で、帯の文より先に出す。
    private def footer(
      canvas : Canvas, hits : Array(Hit), bar : SettingsBar, index : Int32, sheets : Int32, notice : String,
    ) : Nil
      left = MARGIN
      if sheets > 1
        pager(canvas, hits, left, "<", index > 0 ? index - 1 : nil)
        left += PAGER_W
        canvas.text(left + PAGER_TEXT_W / 2, FOOTER_TOP + FOOTER_H / 2, "#{index + 1} / #{sheets}", SMALL_SIZE, TEXT, align: Align::Center)
        left += PAGER_TEXT_W
        pager(canvas, hits, left, ">", index < sheets - 1 ? index + 1 : nil)
        left += PAGER_W + 16.0
      end

      right = WIDTH - MARGIN
      bar.buttons.reverse_each do |button|
        width = (canvas.text_width(button.label, BODY_SIZE) + 36.0).clamp(120.0, 300.0)
        x = right - width
        # 保存していない変更がある間は、保存のボタンを目立たせる。
        primary = button.on && button.value == "primary" && bar.dirty
        button(canvas, x, FOOTER_TOP, width, FOOTER_H, enabled: button.on, filled: primary)
        text, size = fit(canvas, button.label, BODY_SIZE, width - 16.0)
        color = primary ? BACKGROUND : (button.on ? TEXT : MUTED)
        canvas.text(x + width / 2, FOOTER_TOP + FOOTER_H / 2, text, size, color, bold: primary, align: Align::Center)
        hits << Hit.new(x, FOOTER_TOP, width, FOOTER_H, View.set_action(button.key, 0)) if button.on
        right = x - 12.0
      end

      message = notice.empty? ? bar.message : notice
      return if message.empty?

      text, size = fit(canvas, message.lines.first? || "", SMALL_SIZE, right - left - 8.0)
      canvas.text(left, FOOTER_TOP + FOOTER_H / 2, text, size, notice.empty? ? TEXT : WARN)
    end

    private def pager(canvas : Canvas, hits : Array(Hit), x : Float64, label : String, target : Int32?) : Nil
      canvas.fill_rect(x, FOOTER_TOP, PAGER_W, FOOTER_H, BUTTON, radius: CONTROL_RADIUS)
      canvas.text(x + PAGER_W / 2, FOOTER_TOP + FOOTER_H / 2, label, HEADING_SIZE, target ? ACCENT : MUTED, bold: true, align: Align::Center)
      hits << Hit.new(x, FOOTER_TOP, PAGER_W, FOOTER_H, "#{ACTION_SCROLL_PREFIX}#{target}") if target
    end

    private def setting_row(canvas : Canvas, hits : Array(Hit), setting : Setting, y : Float64) : Nil
      width = WIDTH - MARGIN * 2
      middle = y + SETTING_H / 2
      right = WIDTH - MARGIN - 12.0
      control_top = y + (SETTING_H - CONTROL_H) / 2

      if setting.kind.button?
        button_row(canvas, hits, setting, y)
        return
      end

      # 行は枠で囲まず、下の線で区切る。
      divider = y + SETTING_H + SETTING_GAP / 2
      canvas.line(MARGIN, divider, MARGIN + width, divider, LINE, 1.0)
      control_w = case setting.kind
                  when .toggle?   then TOGGLE_W
                  when .choice?   then ARROW_W * 2 + choice_value_width(canvas, setting)
                  when .text?     then TEXT_W
                  when .optional? then OPTIONAL_PILL_W + 8.0 + OPTIONAL_TEXT_W
                  else                 ARROW_W * 2 + VALUE_W
                  end
      text, size = fit(canvas, setting.label, BODY_SIZE, width - 18.0 - control_w - 12.0 - 24.0)
      canvas.text(MARGIN + 18.0, middle, text, size, TEXT)

      case setting.kind
      when .toggle?
        pill(canvas, right - TOGGLE_W, control_top, TOGGLE_W, setting)
        # レーザーでは細かい場所を狙いにくい。行のどこを押しても切り替わるようにする。
        hits << Hit.new(MARGIN, y, width, SETTING_H, View.set_action(setting.key, 0))
      when .text?
        text_box(canvas, hits, setting, right - TEXT_W, y, TEXT_W)
        # 欄の外を押しても打てるようにする。行に押せる場所はほかに無い。
        hits << Hit.new(MARGIN, y, width - TEXT_W - 12.0, SETTING_H, "#{ACTION_EDIT_PREFIX}#{setting.key}") if setting.edit
      when .optional?
        box_x = right - OPTIONAL_TEXT_W
        pill_x = box_x - 8.0 - OPTIONAL_PILL_W
        pill(canvas, pill_x, control_top, OPTIONAL_PILL_W, setting)
        hits << Hit.new(MARGIN, y, pill_x + OPTIONAL_PILL_W - MARGIN, SETTING_H, View.set_action(setting.key, 0))
        text_box(canvas, hits, setting, box_x, y, OPTIONAL_TEXT_W)
      else
        stepper(canvas, hits, setting, y)
      end
    end

    # 候補の値に取る幅。
    #
    # 候補の文言は長いものがある。行の名前が短ければ、その分だけ値の欄を広げて、文言を切らずに出す。
    private def choice_value_width(canvas : Canvas, setting : Setting) : Float64
      wanted = canvas.text_width(setting.value, BODY_SIZE) + 24.0
      label = canvas.text_width(setting.label, BODY_SIZE)
      room = WIDTH - MARGIN * 2 - 18.0 - label - 24.0 - 12.0 - ARROW_W * 2
      Math.max(CHOICE_VALUE_W, Math.min(wanted, room))
    end

    # 入と切の表示。
    private def pill(canvas : Canvas, x : Float64, y : Float64, width : Float64, setting : Setting) : Nil
      canvas.fill_rect(x, y, width, CONTROL_H, setting.on ? OK : BUTTON, radius: CONTROL_H / 2)
      label = t(setting.on ? "dashboard.settings.on" : "dashboard.settings.off")
      value, value_size = fit(canvas, label, BODY_SIZE, width - 16.0)
      canvas.text(x + width / 2, y + CONTROL_H / 2, value, value_size, setting.on ? BACKGROUND : MUTED, bold: true, align: Align::Center)
    end

    # 文字を打つ欄。押すとキーボードが出る。
    private def text_box(canvas : Canvas, hits : Array(Hit), setting : Setting, x : Float64, y : Float64, width : Float64) : Nil
      top = y + (SETTING_H - CONTROL_H) / 2
      canvas.fill_rect(x, top, width, CONTROL_H, PANEL, radius: CONTROL_RADIUS)
      canvas.stroke_rect(x, top, width, CONTROL_H, LINE, radius: CONTROL_RADIUS, line: 1.0)
      # 複数行の値は、1 行へつないで出す。欄は 1 行ぶんしか無い。
      value, size = fit(canvas, setting.value.lines.join(" / "), BODY_SIZE, width - 20.0)
      # 打てない欄は色を落とす。
      canvas.text(x + 10.0, y + SETTING_H / 2, value, size, setting.edit ? TEXT : MUTED)
      hits << Hit.new(x, y, width + 12.0, SETTING_H, "#{ACTION_EDIT_PREFIX}#{setting.key}") if setting.edit
    end

    private def stepper(canvas : Canvas, hits : Array(Hit), setting : Setting, y : Float64) : Nil
      value_w = setting.kind.choice? ? choice_value_width(canvas, setting) : VALUE_W
      control_top = y + (SETTING_H - CONTROL_H) / 2
      # 数値は記号で増減を表す。候補は並びを前後へ移るので、向きを表す記号にする。
      previous, following = setting.kind.stepper? ? {"−", "+"} : {"<", ">"}
      next_x = WIDTH - MARGIN - 12.0 - ARROW_W
      value_x = next_x - value_w
      previous_x = value_x - ARROW_W
      arrow(canvas, hits, previous_x, control_top, previous, View.set_action(setting.key, -1))
      value, value_size = fit(canvas, setting.value, BODY_SIZE, value_w - 12.0)
      canvas.text(value_x + value_w / 2, y + SETTING_H / 2, value, value_size, TEXT, align: Align::Center)
      arrow(canvas, hits, next_x, control_top, following, View.set_action(setting.key, 1))
      # 数値は、値を押すとキーボードで打てる。大きく動かすときに、ボタンを何度も押さずに済む。
      hits << Hit.new(value_x, y, value_w, SETTING_H, "#{ACTION_EDIT_PREFIX}#{setting.key}") if setting.edit
    end

    private def arrow(canvas : Canvas, hits : Array(Hit), x : Float64, y : Float64, label : String, action : String) : Nil
      canvas.fill_rect(x, y, ARROW_W, CONTROL_H, BUTTON, radius: CONTROL_RADIUS)
      canvas.text(x + ARROW_W / 2, y + CONTROL_H / 2, label, HEADING_SIZE, ACCENT, bold: true, align: Align::Center)
      # 押せる範囲は行の高さいっぱいに取る。見た目より広いほうが、レーザーで外しにくい。
      hits << Hit.new(x, y - (SETTING_H - CONTROL_H) / 2, ARROW_W, SETTING_H, action)
    end

    # ボタンの行。幅は文言に合わせ、左へ寄せる。押せないボタンは色を落とし、押せる場所を作らない。
    #
    # 名前が "tab:" で始まるボタンは、設定を変えずにそのタブへ移る。
    private def button_row(canvas : Canvas, hits : Array(Hit), setting : Setting, y : Float64) : Nil
      full = WIDTH - MARGIN * 2
      width = (canvas.text_width(setting.label, BODY_SIZE) + 40.0).clamp(160.0, full)
      button(canvas, MARGIN, y, width, SETTING_H, enabled: setting.on)
      text, size = fit(canvas, setting.label, BODY_SIZE, width - 24.0)
      canvas.text(MARGIN + width / 2, y + SETTING_H / 2, text, size, setting.on ? TEXT : MUTED, align: Align::Center)
      return unless setting.on

      action = setting.key.starts_with?(ACTION_TAB_PREFIX) ? setting.key : View.set_action(setting.key, 0)
      hits << Hit.new(MARGIN, y, width, SETTING_H, action)
    end
  end
end
