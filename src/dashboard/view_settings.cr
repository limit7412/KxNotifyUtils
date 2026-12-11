require "./overlaykit"
require "./models"

module Dashboard
  # 設定のページと、ページを行き来するボタン。View の続きである。
  #
  # 構成は PC 版の設定ウィンドウに合わせてある。上にタブが並び、タブの中は見出しで項目をまとめ、
  # 下の帯に保存のボタンを置く。1 画面に収まらないタブは、下の帯のボタンで送る。
  # 何を並べるかは版ごとに決める（frame/dashboard_settings.cr、pc_settings.cr）。
  # 並べ方と押せる場所は、ライブラリの設定のページ（OvrOverlaykit::SettingsPage）が決める。
  # ここは、このアプリの画面の寸法を渡し、ページの題と戻るボタンを描く。
  class View
    # 押されたときに行うことの名前。usecase.cr がこの名前を見て処理する。
    ACTION_OPEN_SETTINGS  = "settings.open"
    ACTION_CLOSE_SETTINGS = "settings.close"
    # 設定の操作は "set:<行の名前>:<向き>" の形にする。向きは -1（前、減らす）、0（切り替え、押す）、1（次、増やす）。
    ACTION_SET_PREFIX = OvrOverlaykit::Action::SET_PREFIX
    # タブを切り替える行動は "tab:<タブの名前>" の形にする。
    ACTION_TAB_PREFIX = OvrOverlaykit::Action::TAB_PREFIX
    # キーボードを出す行動は "edit:<行の名前>" の形にする。
    ACTION_EDIT_PREFIX = OvrOverlaykit::Action::EDIT_PREFIX
    # タブの中を送る行動は "scroll:<何枚目か>" の形にする。0 から数える。
    ACTION_SCROLL_PREFIX = OvrOverlaykit::Action::SCROLL_PREFIX
    # 中で送れる欄を送る行動は "inner:<何行目から出すか>" の形にする。0 から数える。
    ACTION_INNER_PREFIX = OvrOverlaykit::Action::INNER_PREFIX

    HEADER_BUTTON_W = 132.0
    HEADER_BUTTON_H =  40.0

    TAB_TOP     =  80.0
    TAB_H       =  42.0
    SETTING_TOP = 134.0

    # 下の帯。
    FOOTER_H   = 44.0
    FOOTER_GAP =  8.0
    FOOTER_TOP = HEIGHT - MARGIN - FOOTER_H

    # 設定のページの寸法。タブの上端から下の帯の下端までを使う。
    # 行や部品の寸法は、ライブラリへ移す前の画面の値をそのまま渡す。既定の値には頼らない。
    SETTINGS_STYLE = OvrOverlaykit::SettingsPage::Style.new(
      area: OvrOverlaykit::Rect.new(MARGIN, TAB_TOP, WIDTH - MARGIN * 2, HEIGHT - MARGIN - TAB_TOP),
      tab_h: TAB_H, tab_gap: 6.0, tab_pad: 10.0, tab_pad_tight: 4.0,
      content_gap: SETTING_TOP - TAB_TOP - TAB_H,
      row_h: 46.0, row_gap: 6.0, heading_h: 34.0,
      note_line_h: 24.0, note_pad: 4.0,
      document_pad: 10.0, document_bar_w: 48.0, document_button_h: 44.0, document_min_lines: 5, document_thumb_min: 24.0,
      control_h: 38.0, toggle_w: 104.0, arrow_w: 56.0, value_w: 132.0, choice_value_w: 300.0,
      text_w: 440.0, optional_text_w: 300.0, optional_pill_w: 84.0,
      footer_h: FOOTER_H, footer_gap: FOOTER_GAP, pager_w: 52.0, pager_text_w: 64.0,
      stepper_labels: {"−", "+"}, choice_labels: {"<", ">"}, pager_labels: {"<", ">"}, document_labels: {"▲", "▼"},
      fit_margin: 1.0,
    )

    def self.set_action(key : String, direction : Int32) : String
      OvrOverlaykit::Action.set(key, direction)
    end

    # 設定のページ。直前に描いた、中で送れる欄の様子もここが持つ。
    # 画面の進め方（usecase.cr）は、欄を送る処理（OvrOverlaykit::Scroller）へこれを渡す。
    getter settings_page : OvrOverlaykit::SettingsPage do
      OvrOverlaykit::SettingsPage.new(
        WIDGETS, THEME, SETTINGS_STYLE,
        ->(on : Bool) { t(on ? "dashboard.settings.on" : "dashboard.settings.off") })
    end

    # 保存していない変更があるのに戻ろうとしたときに、下の帯へ出す文。
    def unsaved_notice : String
      t("dashboard.settings.unsaved_close")
    end

    # タブの中が何枚に分かれるか。tab の決め方は render と同じである。
    def sheet_count(canvas : Canvas, snapshot : Snapshot, tab : String? = nil) : Int32
      settings_page.sheet_count(canvas, snapshot.settings, tab)
    end

    # 見出しの右端に置くボタン。
    private def header_button(canvas : Canvas, hits : Array(Hit), label : String, action : String) : Nil
      x = WIDTH - MARGIN - HEADER_BUTTON_W
      y = 44.0 - HEADER_BUTTON_H / 2
      WIDGETS.button(canvas, x, y, HEADER_BUTTON_W, HEADER_BUTTON_H, label)
      hits << Hit.new(x, y, HEADER_BUTTON_W, HEADER_BUTTON_H, action)
    end

    private def draw_settings(
      canvas : Canvas, snapshot : Snapshot, hits : Array(Hit), tab : String?, scroll : Int32, notice : String,
      inner : Int32 = 0,
    ) : Nil
      canvas.text(MARGIN, 44.0, t("dashboard.settings.title"), TITLE_SIZE, TEXT, bold: true)
      header_button(canvas, hits, t("dashboard.settings.close"), ACTION_CLOSE_SETTINGS)
      settings_page.render(canvas, hits, snapshot.settings, snapshot.settings_bar, tab, scroll, notice, inner)
    end
  end
end
