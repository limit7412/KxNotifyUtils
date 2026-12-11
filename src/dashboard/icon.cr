require "./overlaykit"

module Dashboard
  # ダッシュボードのタブに付けるアイコン。
  #
  # SteamVR は、タブの一覧に各アプリの小さな画像を並べる。渡さなければ、タブは空の枠で出る。
  # 画像のファイルを配布物へ足さずに済むよう、画面と同じ Canvas で描く。
  #
  # 地の色と余白と丸み、印の色と線の太さは、KxFrameControllerManager のタブのアイコンと同じ値にしてある。
  # ダッシュボードでは 2 つのタブが隣に並ぶので、絵柄だけを変えて同じ作者の道具だと分かるようにする。
  # 絵柄はベルで、実行ファイルのアイコン（tools/generate_icon.py）も同じ数値で描く。
  #
  # 版の名前に -test が付くプレリリースでは、地と印の色を入れ替える。
  # 安定版と並べて入れているときに、どちらが動いているかをタブの一覧で見分けられる。
  module Icon
    SIZE = 128

    # 画面の枠の色（View::PANEL）と強調の色（View::ACCENT）。安定版では前者が地、後者が印になる。
    PANEL       = Color.hex(0x1f232b)
    ACCENT      = Color.hex(0x5aa9ff)
    TRANSPARENT = Color.new(0.0, 0.0, 0.0, 0.0)

    # プレリリースの版の名前に付く印。運用しているタグは X.Y.Z と X.Y.Z-testN だけである。
    TEST_MARK = "-test"

    # その版のアイコンで、地と印の色を入れ替えるか。
    def self.inverted?(version : String) : Bool
      version.includes?(TEST_MARK)
    end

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

    # canvas の全体へ描く。正方形の描画先を渡す。inverted なら、地と印の色を入れ替える。
    def self.render(canvas : Canvas, inverted : Bool = false) : Nil
      background, glyph = inverted ? {ACCENT, PANEL} : {PANEL, ACCENT}
      size = canvas.width.to_f
      center = size / 2
      width = size * STROKE
      canvas.clear(TRANSPARENT)
      canvas.fill_rect(size * INSET, size * INSET, size * (1 - INSET * 2), size * (1 - INSET * 2), background, radius: size * CORNER)

      dome_y = center + size * DOME_Y
      radius = size * DOME_RADIUS
      rim_y = center + size * RIM_Y
      flare = size * FLARE
      overlap = size * OVERLAP

      # 釣鐘の中を塗る。丸い頭は円で、胴は下へ行くほど広がる形を 1 画素の高さの帯を重ねて描く。
      # 帯は画素の境目に揃える。ずれていると、隣り合う帯の縁が半透明どうしで重なり、印の色が地の色に沈む。
      # 縁のぎざぎざは、あとで上から引く輪郭の線が隠す。
      canvas.fill_rect(center - radius, dome_y - radius, radius * 2, radius * 2, glyph, radius: radius)
      top = dome_y.floor
      (rim_y - top).ceil.to_i.times do |row|
        y = top + row
        half = radius + flare * ((y + 0.5 - dome_y) / (rim_y - dome_y)).clamp(0.0, 1.0)
        canvas.fill_rect(center - half, y, half * 2, 1.0, glyph)
      end

      # 輪郭。釣鐘の丸い頭と、そこから受け皿へ広がりながら下りる両側の線。
      canvas.arc(center, dome_y, radius, Math::PI, Math::PI * 2, glyph, width)
      canvas.line(center - radius, dome_y - overlap, center - radius - flare, rim_y, glyph, width)
      canvas.line(center + radius, dome_y - overlap, center + radius + flare, rim_y, glyph, width)
      # 受け皿。
      canvas.line(center - size * RIM_HALF, rim_y, center + size * RIM_HALF, rim_y, glyph, width)
      # 頭の上のつまみ。下の端は頭の線の中へ入れる。
      canvas.line(center, dome_y - radius - size * KNOB_LENGTH, center, dome_y - radius, glyph, width)
      # 受け皿の下の振り子。線の太さに近い大きさの丸で、上の端を受け皿へ重ねる。
      clapper = size * CLAPPER_RADIUS
      clapper_y = rim_y + width / 2 + clapper - overlap * 2
      canvas.fill_rect(center - clapper, clapper_y - clapper, clapper * 2, clapper * 2, glyph, radius: clapper)
    end
  end
end
