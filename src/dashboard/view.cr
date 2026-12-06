require "./canvas"
require "./models"

module Dashboard
  # 画面を描く。
  #
  # 描くだけで状態は持たない。同じ入力からは同じ画面ができる。
  # 文字は translate を通して引き、言語の扱いは呼び出し側に任せる。
  # 押せる場所は無い。見るだけの画面であり、設定は設定ファイルと PC 版から変える。
  class View
    WIDTH  = 1024
    HEIGHT =  640

    BACKGROUND = Color.hex(0x15171c)
    PANEL      = Color.hex(0x1f232b)
    LINE       = Color.hex(0x333944)
    TEXT       = Color.hex(0xe8eaee)
    MUTED      = Color.hex(0x9aa3b2)
    ACCENT     = Color.hex(0x5aa9ff)
    OK         = Color.hex(0x4cc38a)
    WARN       = Color.hex(0xe5b454)
    NG         = Color.hex(0xef6b6b)

    MARGIN       = 24.0
    TITLE_SIZE   = 26.0
    HEADING_SIZE = 22.0
    BODY_SIZE    = 20.0
    SMALL_SIZE   = 16.0

    CARD_TOP = 84.0
    CARD_H   = 96.0
    CARD_GAP = 16.0

    RECENT_TOP = 220.0
    ROW_H      =  52.0

    # 長い文字列を枠へ収めるとき、ここまでは字を小さくする。それでも収まらなければ末尾を「…」で切る。
    MIN_FIT_RATIO = 0.72

    def initialize(@translate : Proc(String, Hash(String, String), String))
    end

    def t(key : String, vars = {} of String => String) : String
      @translate.call(key, vars)
    end

    def render(canvas : Canvas, snapshot : Snapshot) : Nil
      canvas.clear(BACKGROUND)
      header(canvas, snapshot)
      cards(canvas, snapshot)
      recent(canvas, snapshot)
    end

    private def header(canvas : Canvas, snapshot : Snapshot) : Nil
      canvas.text(MARGIN, 44.0, "KxNotifyUtils", TITLE_SIZE, TEXT, bold: true)
      canvas.text(WIDTH - MARGIN, 44.0, t("dashboard.version", {"version" => snapshot.version}), SMALL_SIZE, MUTED, align: Align::Right)
      canvas.line(MARGIN, 68.0, WIDTH - MARGIN, 68.0, LINE)
    end

    # 上に 3 枚並べる。XSOverlay、PC 版、バッテリーの順である。
    private def cards(canvas : Canvas, snapshot : Snapshot) : Nil
      width = (WIDTH - MARGIN * 2 - CARD_GAP * 2) / 3
      card(canvas, MARGIN, width, t("dashboard.xsoverlay.title"), *xsoverlay(snapshot))
      card(canvas, MARGIN + width + CARD_GAP, width, t("dashboard.pc.title"), *pc(snapshot))
      card(canvas, MARGIN + (width + CARD_GAP) * 2, width, t("dashboard.battery.title"), *battery(snapshot))
    end

    private def xsoverlay(snapshot : Snapshot) : {String, Color}
      snapshot.xsoverlay_connected ? {t("dashboard.xsoverlay.connected"), OK} : {t("dashboard.xsoverlay.disconnected"), NG}
    end

    private def pc(snapshot : Snapshot) : {String, Color}
      return {t("dashboard.pc.disabled"), MUTED} unless snapshot.relay_enabled
      return {t("dashboard.pc.waiting", {"port" => snapshot.relay_port.to_s}), MUTED} if snapshot.pc_clients == 0

      {t("dashboard.pc.connected", {"count" => snapshot.pc_clients.to_s}), OK}
    end

    private def battery(snapshot : Snapshot) : {String, Color}
      status = snapshot.battery
      return {t("dashboard.battery.unknown"), MUTED} unless status

      key = status.charging ? "dashboard.battery.charging" : "dashboard.battery.discharging"
      color = if status.charging || status.percent > 20
                OK
              elsif status.percent > 10
                WARN
              else
                NG
              end
      {t(key, {"percent" => status.percent.to_s}), color}
    end

    private def card(canvas : Canvas, x : Float64, width : Float64, title : String, value : String, color : Color) : Nil
      canvas.fill_rect(x, CARD_TOP, width, CARD_H, PANEL, radius: 10.0)
      canvas.text(x + 18.0, CARD_TOP + 28.0, fit(canvas, title, SMALL_SIZE, width - 36.0)[0], SMALL_SIZE, MUTED)
      canvas.fill_rect(x + 18.0, CARD_TOP + 56.0, 12.0, 12.0, color, radius: 6.0)
      text, size = fit(canvas, value, BODY_SIZE, width - 36.0 - 22.0)
      canvas.text(x + 40.0, CARD_TOP + 62.0, text, size, TEXT)
    end

    private def recent(canvas : Canvas, snapshot : Snapshot) : Nil
      canvas.text(MARGIN, RECENT_TOP, t("dashboard.recent.title"), HEADING_SIZE, TEXT, bold: true)
      if snapshot.suppressing
        canvas.text(WIDTH - MARGIN, RECENT_TOP, t("dashboard.recent.suppressing"), SMALL_SIZE, MUTED, align: Align::Right)
      end

      top = RECENT_TOP + 28.0
      if snapshot.recent.empty?
        canvas.fill_rect(MARGIN, top, WIDTH - MARGIN * 2, ROW_H, PANEL, radius: 10.0)
        canvas.text(MARGIN + 18.0, top + ROW_H / 2, t("dashboard.recent.empty"), BODY_SIZE, MUTED)
        return
      end

      snapshot.recent.each_with_index do |entry, index|
        y = top + index * (ROW_H + 8.0)
        break if y + ROW_H > HEIGHT - MARGIN

        canvas.fill_rect(MARGIN, y, WIDTH - MARGIN * 2, ROW_H, PANEL, radius: 10.0)
        canvas.text(MARGIN + 18.0, y + ROW_H / 2, entry.at.to_s("%H:%M"), BODY_SIZE, MUTED)
        origin = t(entry.origin.pc? ? "dashboard.recent.origin_pc" : "dashboard.recent.origin_frame")
        canvas.text(MARGIN + 100.0, y + ROW_H / 2, origin, SMALL_SIZE, entry.origin.pc? ? ACCENT : WARN)
        text, size = fit(canvas, entry.title, BODY_SIZE, WIDTH - MARGIN * 2 - 190.0 - 18.0)
        canvas.text(MARGIN + 190.0, y + ROW_H / 2, text, size, TEXT)
      end
    end

    # 文字列を幅へ収める。まず字を小さくし、それでも収まらなければ末尾を「…」で切る。
    private def fit(canvas : Canvas, text : String, size : Float64, width : Float64) : {String, Float64}
      measured = canvas.text_width(text, size)
      return {text, size} if measured <= width

      shrunk = Math.max(size * width / measured, size * MIN_FIT_RATIO)
      return {text, shrunk} if canvas.text_width(text, shrunk) <= width

      chars = text.chars
      until chars.empty?
        chars.pop
        candidate = "#{chars.join}…"
        return {candidate, shrunk} if canvas.text_width(candidate, shrunk) <= width
      end
      {"…", shrunk}
    end
  end
end
