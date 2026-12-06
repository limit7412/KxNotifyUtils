require "./canvas"
require "./models"

module Dashboard
  # 設定のページと、ページを行き来するボタン。View の続きである。
  #
  # 項目は Snapshot の settings にあるものを上から並べる。何を並べるかは版ごとに決める
  # （frame_settings.cr、pc_settings.cr）。ここは並べ方と押せる場所だけを決める。
  class View
    # 押されたときに行うことの名前。usecase.cr がこの名前を見て処理する。
    ACTION_OPEN_SETTINGS  = "settings.open"
    ACTION_CLOSE_SETTINGS = "settings.close"
    # 設定の変更は "set:<項目の名前>:<向き>" の形にする。向きは -1（前、減らす）、0（切り替え）、1（次、増やす）。
    ACTION_SET_PREFIX = "set:"

    HEADER_BUTTON_W = 132.0
    HEADER_BUTTON_H =  40.0

    SETTING_TOP = 84.0
    SETTING_H   = 52.0
    SETTING_GAP =  6.0
    # 入と切の表示の幅。
    TOGGLE_W = 104.0
    # 値を前後へ動かすボタンの幅と、その間に出す値の幅。
    ARROW_W   =  56.0
    VALUE_W   = 168.0
    CONTROL_H =  40.0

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

    private def settings_page(canvas : Canvas, snapshot : Snapshot, hits : Array(Hit)) : Nil
      canvas.text(MARGIN, 44.0, t("dashboard.settings.title"), TITLE_SIZE, TEXT, bold: true)
      header_button(canvas, hits, t("dashboard.settings.close"), ACTION_CLOSE_SETTINGS)
      canvas.line(MARGIN, 68.0, WIDTH - MARGIN, 68.0, LINE)

      snapshot.settings.first(visible_settings).each_with_index do |setting, index|
        setting_row(canvas, hits, setting, SETTING_TOP + index * (SETTING_H + SETTING_GAP))
      end
    end

    # 枠に入り切る項目の数。
    private def visible_settings : Int32
      ((HEIGHT - MARGIN - SETTING_TOP + SETTING_GAP) / (SETTING_H + SETTING_GAP)).floor.to_i
    end

    private def setting_row(canvas : Canvas, hits : Array(Hit), setting : Setting, y : Float64) : Nil
      width = WIDTH - MARGIN * 2
      canvas.fill_rect(MARGIN, y, width, SETTING_H, PANEL, radius: 10.0)
      middle = y + SETTING_H / 2
      right = WIDTH - MARGIN - 12.0
      control_top = y + (SETTING_H - CONTROL_H) / 2

      control_w = setting.kind.toggle? ? TOGGLE_W : ARROW_W * 2 + VALUE_W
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
      value_x = next_x - VALUE_W
      previous_x = value_x - ARROW_W
      arrow(canvas, hits, previous_x, control_top, previous, View.set_action(setting.key, -1))
      value, value_size = fit(canvas, setting.value, BODY_SIZE, VALUE_W - 12.0)
      canvas.text(value_x + VALUE_W / 2, middle, value, value_size, TEXT, align: Align::Center)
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
