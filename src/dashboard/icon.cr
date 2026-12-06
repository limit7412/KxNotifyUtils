require "./canvas"

module Dashboard
  # ダッシュボードのタブに付けるアイコン。
  #
  # SteamVR は、タブの一覧に各アプリの小さな画像を並べる。渡さなければ、タブは空の枠で出る。
  # 画像のファイルを配布物へ足さずに済むよう、画面と同じ Canvas で描く。
  #
  # 地の色と余白と丸み、印の色と線の太さは、KxFrameControllerManager のタブのアイコンと同じ値にしてある。
  # ダッシュボードでは 2 つのタブが隣に並ぶので、絵柄だけを変えて同じ作者の道具だと分かるようにする。
  # 絵柄はベルで、実行ファイルのアイコン（tools/generate_icon.py）も同じ数値で描く。
  module Icon
    SIZE = 128

    # 画面の枠の色（View::PANEL）と同じ。
    BACKGROUND = Color.hex(0x1f232b)
    # 画面の強調の色（View::ACCENT）と同じ。
    GLYPH       = Color.hex(0x5aa9ff)
    TRANSPARENT = Color.new(0.0, 0.0, 0.0, 0.0)

    # 以下は一辺に対する比である。tools/generate_icon.py と揃える。
    #
    # 地の外側の余白と、角の丸み。
    INSET  = 0.06
    CORNER =  0.2
    # 線の太さ。
    STROKE = 0.08
    # 釣鐘の丸い頭の中心の高さ（一辺の中央から下向きを正とする）と半径。
    DOME_Y      = -0.03
    DOME_RADIUS =  0.19
    # 受け皿の線の高さと、左右への張り出し。釣鐘の裾は、受け皿の高さで FLARE だけ外へ広がる。
    RIM_Y    = 0.17
    RIM_HALF = 0.31
    FLARE    = 0.05
    # 頭の上のつまみの長さと、下の振り子の半径。
    KNOB_LENGTH    =  0.09
    CLAPPER_RADIUS = 0.055
    # 線の継ぎ目を重ねる長さ。端どうしを突き合わせると、縁のぼかしが重なって細い筋が見える。
    OVERLAP = 0.01

    # canvas の全体へ描く。正方形の描画先を渡す。
    def self.render(canvas : Canvas) : Nil
      size = canvas.width.to_f
      center = size / 2
      width = size * STROKE
      canvas.clear(TRANSPARENT)
      canvas.fill_rect(size * INSET, size * INSET, size * (1 - INSET * 2), size * (1 - INSET * 2), BACKGROUND, radius: size * CORNER)

      dome_y = center + size * DOME_Y
      radius = size * DOME_RADIUS
      rim_y = center + size * RIM_Y
      flare = size * FLARE
      overlap = size * OVERLAP
      # 釣鐘の丸い頭と、そこから受け皿へ広がりながら下りる両側の線。
      canvas.arc(center, dome_y, radius, Math::PI, Math::PI * 2, GLYPH, width)
      canvas.line(center - radius, dome_y - overlap, center - radius - flare, rim_y, GLYPH, width)
      canvas.line(center + radius, dome_y - overlap, center + radius + flare, rim_y, GLYPH, width)
      # 受け皿。
      canvas.line(center - size * RIM_HALF, rim_y, center + size * RIM_HALF, rim_y, GLYPH, width)
      # 頭の上のつまみ。下の端は頭の線の中へ入れる。
      canvas.line(center, dome_y - radius - size * KNOB_LENGTH, center, dome_y - radius, GLYPH, width)
      # 受け皿の下の振り子。線の太さに近い大きさの丸で、上の端を受け皿へ重ねる。
      clapper = size * CLAPPER_RADIUS
      clapper_y = rim_y + width / 2 + clapper - overlap * 2
      canvas.fill_rect(center - clapper, clapper_y - clapper, clapper * 2, clapper * 2, GLYPH, radius: clapper)
    end
  end
end
