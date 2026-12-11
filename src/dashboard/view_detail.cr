require "./overlaykit"
require "./models"

module Dashboard
  # 通知 1 件の内容のページ。View の続きである。
  #
  # 一覧の行は件名を 1 行に切って出す。ここでは件名と本文を、折り返してすべて出す。
  # 1 画面に収まらない本文は、設定のページと同じ下の帯のボタンで枚を送る。
  class View
    # 一覧の行を押したときの行動は "row:<通知の名前>" の形にする。
    ACTION_ROW_PREFIX = "row:"
    # 内容のページから一覧へ戻る。
    ACTION_CLOSE_DETAIL = "detail.close"

    DETAIL_TOP    = 88.0
    DETAIL_LINE_H = 30.0
    # 件名と本文の間の空き。
    DETAIL_GAP = 14.0

    private def detail_page(canvas : Canvas, row : Row, hits : Array(Hit), scroll : Int32) : Nil
      canvas.text(MARGIN, 44.0, t("dashboard.detail.title"), TITLE_SIZE, TEXT, bold: true)
      header_button(canvas, hits, t("dashboard.settings.close"), ACTION_CLOSE_DETAIL)
      canvas.line(MARGIN, 68.0, WIDTH - MARGIN, 68.0, LINE)

      # 時刻と出どころ。出どころの色は一覧と同じで、届かなかった通知は赤になる。
      time = row.at.to_s("%H:%M")
      canvas.text(MARGIN + 4.0, DETAIL_TOP + 12.0, time, BODY_SIZE, MUTED)
      label, label_size = fit(canvas, row.label, BODY_SIZE, WIDTH - MARGIN * 2 - 100.0)
      canvas.text(MARGIN + 4.0 + canvas.text_width(time, BODY_SIZE) + 16.0, DETAIL_TOP + 12.0, label, label_size, color(row.label_tone))

      sheets = detail_sheets(canvas, row)
      index = scroll.clamp(0, sheets.size - 1)
      y = DETAIL_TOP + 44.0
      sheets[index].each do |line|
        if line.gap
          y += DETAIL_GAP
          next
        end
        canvas.text(MARGIN + 4.0, y + DETAIL_LINE_H / 2, line.text, BODY_SIZE, line.muted ? MUTED : TEXT, bold: line.bold)
        y += DETAIL_LINE_H
      end

      return if sheets.size < 2

      pager(canvas, hits, MARGIN, "<", index > 0 ? index - 1 : nil)
      canvas.text(
        MARGIN + PAGER_W + PAGER_TEXT_W / 2, FOOTER_TOP + FOOTER_H / 2, "#{index + 1} / #{sheets.size}",
        SMALL_SIZE, TEXT, align: Align::Center)
      pager(canvas, hits, MARGIN + PAGER_W + PAGER_TEXT_W, ">", index < sheets.size - 1 ? index + 1 : nil)
    end

    # 内容のページが何枚に分かれるか。
    def detail_sheet_count(canvas : Canvas, row : Row) : Int32
      detail_sheets(canvas, row).size
    end

    # 内容のページの 1 行。gap は件名と本文の間の空きを表す。
    private record DetailLine, text : String, bold : Bool = false, muted : Bool = false, gap : Bool = false

    # 件名と本文を折り返し、1 画面に収まる枚へ分ける。枚は必ず 1 枚以上ある。
    #
    # 分けた結果は通知ごとに覚えておく。枚を送るたびと、1 秒ごとの描き直しのたびに、長い本文を折り返し直さない。
    private def detail_sheets(canvas : Canvas, row : Row) : Array(Array(DetailLine))
      cached = @detail_cache
      return cached[1] if cached && cached[0] == row

      sheets = build_detail_sheets(canvas, row)
      @detail_cache = {row, sheets}
      sheets
    end

    @detail_cache : {Row, Array(Array(DetailLine))}?

    private def build_detail_sheets(canvas : Canvas, row : Row) : Array(Array(DetailLine))
      width = WIDTH - MARGIN * 2 - 8.0
      lines = wrap(canvas, row.title, BODY_SIZE, width, bold: true).map { |text| DetailLine.new(text, bold: true) }
      lines << DetailLine.new("", gap: true)
      if row.body.strip.empty?
        lines << DetailLine.new(t("dashboard.detail.no_body"), muted: true)
      else
        wrap(canvas, row.body, BODY_SIZE, width).each { |text| lines << DetailLine.new(text) }
      end

      limit = FOOTER_TOP - FOOTER_GAP
      sheets = [[] of DetailLine]
      y = DETAIL_TOP + 44.0
      lines.each do |line|
        height = line.gap ? DETAIL_GAP : DETAIL_LINE_H
        if y + height > limit && !sheets.last.empty?
          sheets << [] of DetailLine
          y = DETAIL_TOP + 44.0
          # 枚の先頭に空きだけを置かない。
          next if line.gap
        end
        sheets.last << line
        y += height
      end
      sheets
    end
  end
end
