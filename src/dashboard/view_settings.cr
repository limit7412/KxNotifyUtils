require "./canvas"
require "./models"

module Dashboard
  # 設定のページと、ページを行き来するボタン。View の続きである。
  #
  # 構成は PC 版の設定ウィンドウに合わせてある。上にタブが並び、タブの中は見出しで項目をまとめる。
  # 何を並べるかは版ごとに決める（frame/dashboard_settings.cr、pc_settings.cr）。
  # ここは並べ方と押せる場所だけを決める。
  class View
    # 押されたときに行うことの名前。usecase.cr がこの名前を見て処理する。
    ACTION_OPEN_SETTINGS  = "settings.open"
    ACTION_CLOSE_SETTINGS = "settings.close"
    # 設定の変更は "set:<項目の名前>:<向き>" の形にする。向きは -1（前、減らす）、0（切り替え）、1（次、増やす）。
    ACTION_SET_PREFIX = "set:"

    # タブを切り替える行動は "tab:<タブの名前>" の形にする。
    ACTION_TAB_PREFIX = "tab:"

    HEADER_BUTTON_W = 132.0
    HEADER_BUTTON_H =  40.0

    TAB_TOP = 80.0
    TAB_H   = 42.0
    TAB_GAP =  6.0

    SETTING_TOP = 134.0
    SETTING_H   =  46.0
    SETTING_GAP =   6.0
    # 見出しの行の高さ。
    HEADING_H = 34.0
    # 入と切の表示の幅。
    TOGGLE_W = 104.0
    # 値を前後へ動かすボタンの幅と、その間に出す値の幅。候補は文言が長いので広く取る。
    ARROW_W        =  56.0
    VALUE_W        = 132.0
    CHOICE_VALUE_W = 300.0
    CONTROL_H      =  38.0

    def self.set_action(key : String, direction : Int32) : String
      "#{ACTION_SET_PREFIX}#{key}:#{direction}"
    end

    # 見出しの右端に置くボタン。
    private def header_button(canvas : Canvas, hits : Array(Hit), label : String, action : String) : Nil
      x = WIDTH - MARGIN - HEADER_BUTTON_W
      y = 44.0 - HEADER_BUTTON_H / 2
      canvas.fill_rect(x, y, HEADER_BUTTON_W, HEADER_BUTTON_H, PANEL, radius: 10.0)
      canvas.stroke_rect(x, y, HEADER_BUTTON_W, HEADER_BUTTON_H, LINE, radius: 10.0)
      text, size = fit(canvas, label, BODY_SIZE, HEADER_BUTTON_W - 20.0)
      canvas.text(x + HEADER_BUTTON_W / 2, 44.0, text, size, TEXT, align: Align::Center)
      hits << Hit.new(x, y, HEADER_BUTTON_W, HEADER_BUTTON_H, action)
    end

    private def settings_page(canvas : Canvas, snapshot : Snapshot, hits : Array(Hit), tab : String?) : Nil
      canvas.text(MARGIN, 44.0, t("dashboard.settings.title"), TITLE_SIZE, TEXT, bold: true)
      header_button(canvas, hits, t("dashboard.settings.close"), ACTION_CLOSE_SETTINGS)
      canvas.line(MARGIN, 68.0, WIDTH - MARGIN, 68.0, LINE)

      tabs = snapshot.settings
      current = tabs.find { |candidate| candidate.key == tab } || tabs.first
      tab_row(canvas, hits, tabs, current)

      y = SETTING_TOP
      current.settings.each do |setting|
        height = setting.kind.heading? ? HEADING_H : SETTING_H
        # 枠に入り切らない項目は出さない。項目の数は、版ごとの定義の側で 1 画面に収めてある。
        break if y + height > HEIGHT - MARGIN

        if setting.kind.heading?
          canvas.text(MARGIN + 4.0, y + HEADING_H / 2 + 4.0, setting.label, SMALL_SIZE, MUTED, bold: true)
        else
          setting_row(canvas, hits, setting, y)
        end
        y += height + SETTING_GAP
      end
    end

    # タブを横に並べ、幅を等分する。PC 版の設定ウィンドウのタブと同じ順に並ぶ。
    private def tab_row(canvas : Canvas, hits : Array(Hit), tabs : Array(SettingsTab), current : SettingsTab) : Nil
      width = (WIDTH - MARGIN * 2 - TAB_GAP * (tabs.size - 1)) / tabs.size
      tabs.each_with_index do |tab, index|
        x = MARGIN + (width + TAB_GAP) * index
        selected = tab.key == current.key
        canvas.fill_rect(x, TAB_TOP, width, TAB_H, selected ? PANEL : BACKGROUND, radius: 8.0)
        canvas.stroke_rect(x, TAB_TOP, width, TAB_H, selected ? ACCENT : LINE, radius: 8.0)
        text, size = fit(canvas, tab.label, SMALL_SIZE, width - 12.0)
        canvas.text(x + width / 2, TAB_TOP + TAB_H / 2, text, size, selected ? TEXT : MUTED, bold: selected, align: Align::Center)
        hits << Hit.new(x, TAB_TOP, width, TAB_H, "#{ACTION_TAB_PREFIX}#{tab.key}")
      end
    end

    private def setting_row(canvas : Canvas, hits : Array(Hit), setting : Setting, y : Float64) : Nil
      width = WIDTH - MARGIN * 2
      canvas.fill_rect(MARGIN, y, width, SETTING_H, PANEL, radius: 10.0)
      middle = y + SETTING_H / 2
      right = WIDTH - MARGIN - 12.0
      control_top = y + (SETTING_H - CONTROL_H) / 2

      value_w = setting.kind.choice? ? CHOICE_VALUE_W : VALUE_W
      control_w = setting.kind.toggle? ? TOGGLE_W : ARROW_W * 2 + value_w
      text, size = fit(canvas, setting.label, BODY_SIZE, width - 18.0 - control_w - 12.0 - 24.0)
      canvas.text(MARGIN + 18.0, middle, text, size, TEXT)

      if setting.kind.toggle?
        x = right - TOGGLE_W
        canvas.fill_rect(x, control_top, TOGGLE_W, CONTROL_H, setting.on ? OK : LINE, radius: CONTROL_H / 2)
        value, value_size = fit(canvas, setting.value, BODY_SIZE, TOGGLE_W - 16.0)
        canvas.text(x + TOGGLE_W / 2, middle, value, value_size, setting.on ? BACKGROUND : TEXT, bold: true, align: Align::Center)
        # レーザーでは細かい場所を狙いにくい。行のどこを押しても切り替わるようにする。
        hits << Hit.new(MARGIN, y, width, SETTING_H, View.set_action(setting.key, 0))
        return
      end

      # 数値は記号で増減を表す。候補は並びを前後へ移るので、向きを表す記号にする。
      previous, following = setting.kind.stepper? ? {"−", "+"} : {"<", ">"}
      next_x = right - ARROW_W
      value_x = next_x - value_w
      previous_x = value_x - ARROW_W
      arrow(canvas, hits, previous_x, control_top, previous, View.set_action(setting.key, -1))
      value, value_size = fit(canvas, setting.value, BODY_SIZE, value_w - 12.0)
      canvas.text(value_x + value_w / 2, middle, value, value_size, TEXT, align: Align::Center)
      arrow(canvas, hits, next_x, control_top, following, View.set_action(setting.key, 1))
    end

    private def arrow(canvas : Canvas, hits : Array(Hit), x : Float64, y : Float64, label : String, action : String) : Nil
      canvas.fill_rect(x, y, ARROW_W, CONTROL_H, BACKGROUND, radius: 8.0)
      canvas.stroke_rect(x, y, ARROW_W, CONTROL_H, LINE, radius: 8.0)
      canvas.text(x + ARROW_W / 2, y + CONTROL_H / 2, label, HEADING_SIZE, TEXT, bold: true, align: Align::Center)
      # 押せる範囲は行の高さいっぱいに取る。見た目より広いほうが、レーザーで外しにくい。
      hits << Hit.new(x, y - (SETTING_H - CONTROL_H) / 2, ARROW_W, SETTING_H, action)
    end
  end
end
