require "./canvas"

module Dashboard
  # ダッシュボードのタブに付けるアイコン。
  #
  # SteamVR は、タブの一覧に各アプリの小さな画像を並べる。渡さなければ、タブは空の枠で出る。
  # 画像のファイルを配布物へ足さずに済むよう、画面と同じ Canvas で描く。
  # 絵柄は実行ファイルのアイコン（tools/generate_icon.py）と同じベルで、形を決める数値もそこから写した。
  module Icon
    SIZE = 128

    BACKGROUND  = Color.hex(0x1f2a37)
    GLYPH       = Color.hex(0xffffff)
    TRANSPARENT = Color.new(0.0, 0.0, 0.0, 0.0)

    # canvas の全体へ描く。正方形の描画先を渡す。
    def self.render(canvas : Canvas) : Nil
      size = canvas.width.to_f
      center = size / 2
      canvas.clear(TRANSPARENT)
      canvas.fill_rect(0.0, 0.0, size, size, BACKGROUND, radius: size * 0.22)

      # 釣鐘の本体。下へ行くほど広がる形を、1 画素の高さの帯を重ねて描く。
      # 帯は画素の境目に揃える。ずれていると、隣り合う帯の縁が半透明どうしで重なり、白が灰色に沈む。
      top = (center - size * 0.24).round
      height = size * 0.36
      height.ceil.to_i.times do |row|
        t = (row + 0.5) / height
        next if t > 1.0
        half = size * (0.10 + 0.20 * t ** 1.5)
        canvas.fill_rect(center - half, top + row, half * 2, 1.0, GLYPH)
      end

      # 上のつまみ、受け皿、振り子。
      disc(canvas, center, center - size * 0.28, size * 0.045)
      canvas.fill_rect(center - size * 0.34, center + size * 0.12, size * 0.68, size * 0.05, GLYPH)
      disc(canvas, center, center + size * 0.24, size * 0.07)
    end

    private def self.disc(canvas : Canvas, cx : Float64, cy : Float64, radius : Float64) : Nil
      canvas.fill_rect(cx - radius, cy - radius, radius * 2, radius * 2, GLYPH, radius: radius)
    end
  end
end
