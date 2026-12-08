require "log"
require "./canvas"

module Dashboard
  # GDI+ のフラット API のうち、画面を描くのに要る分だけの宣言。
  #
  # gdiplus.dll は Windows が最初から持っている。配布物に足す DLL は無い。
  # どの関数も GpStatus を返し、0 が成功である。
  @[Link("gdiplus")]
  lib LibGdiplus
    alias Status = Int32

    OK = 0

    # PixelFormat32bppARGB。メモリ上は B、G、R、A の順で、色は乗算済みでない。
    PIXEL_FORMAT_32BPP_ARGB = 0x26200A
    # UnitWorld と UnitPixel。線の太さは UnitWorld で渡し、描く倍率に従わせる。
    UNIT_WORLD = 0
    UNIT_PIXEL = 2
    # SmoothingModeAntiAlias
    SMOOTHING_ANTI_ALIAS = 4
    # TextRenderingHintAntiAliasGridFit。字の線を画素の境目へ寄せてから、縁をなめらかにする。
    # 寄せない描き方（TextRenderingHintAntiAlias）では、細い線が 2 つの画素にまたがって淡くなる。
    # ClearType は背景が決まっている前提の描き方であり、画素として渡す用途に合わない。
    TEXT_ANTI_ALIAS_GRID_FIT = 3
    # PixelOffsetModeHalf。整数の座標を画素の境目に置く。cairo と同じ置き方である。
    PIXEL_OFFSET_HALF = 4
    # FillModeAlternate
    FILL_ALTERNATE = 0
    # MatrixOrderPrepend
    MATRIX_ORDER_PREPEND = 0
    # FlushIntentionSync
    FLUSH_SYNC = 1

    FONT_STYLE_REGULAR = 0
    FONT_STYLE_BOLD    = 1

    # StringFormatFlagsMeasureTrailingSpaces と StringFormatFlagsNoWrap
    FORMAT_MEASURE_TRAILING_SPACES = 0x0800
    FORMAT_NO_WRAP                 = 0x1000

    struct StartupInput
      gdiplus_version : UInt32
      debug_event_callback : Void*
      suppress_background_thread : Int32
      suppress_external_codecs : Int32
    end

    struct RectF
      x : Float32
      y : Float32
      width : Float32
      height : Float32
    end

    struct Guid
      data1 : UInt32
      data2 : UInt16
      data3 : UInt16
      data4 : UInt8[8]
    end

    fun startup = GdiplusStartup(token : LibC::SizeT*, input : StartupInput*, output : Void*) : Status

    fun create_bitmap_from_scan0 = GdipCreateBitmapFromScan0(width : Int32, height : Int32, stride : Int32, format : Int32, scan0 : UInt8*, bitmap : Void**) : Status
    fun dispose_image = GdipDisposeImage(image : Void*) : Status
    fun save_image_to_file = GdipSaveImageToFile(image : Void*, filename : UInt16*, encoder : Guid*, parameters : Void*) : Status

    fun get_image_graphics_context = GdipGetImageGraphicsContext(image : Void*, graphics : Void**) : Status
    fun delete_graphics = GdipDeleteGraphics(graphics : Void*) : Status
    fun flush = GdipFlush(graphics : Void*, intention : Int32) : Status
    fun scale_world_transform = GdipScaleWorldTransform(graphics : Void*, sx : Float32, sy : Float32, order : Int32) : Status
    fun set_smoothing_mode = GdipSetSmoothingMode(graphics : Void*, mode : Int32) : Status
    fun set_text_rendering_hint = GdipSetTextRenderingHint(graphics : Void*, hint : Int32) : Status
    fun set_pixel_offset_mode = GdipSetPixelOffsetMode(graphics : Void*, mode : Int32) : Status
    fun graphics_clear = GdipGraphicsClear(graphics : Void*, color : UInt32) : Status

    fun create_solid_fill = GdipCreateSolidFill(color : UInt32, brush : Void**) : Status
    fun delete_brush = GdipDeleteBrush(brush : Void*) : Status
    fun create_pen1 = GdipCreatePen1(color : UInt32, width : Float32, unit : Int32, pen : Void**) : Status
    fun delete_pen = GdipDeletePen(pen : Void*) : Status

    fun create_path = GdipCreatePath(fill_mode : Int32, path : Void**) : Status
    fun delete_path = GdipDeletePath(path : Void*) : Status
    fun add_path_arc = GdipAddPathArc(path : Void*, x : Float32, y : Float32, width : Float32, height : Float32, start_angle : Float32, sweep_angle : Float32) : Status
    fun add_path_rectangle = GdipAddPathRectangle(path : Void*, x : Float32, y : Float32, width : Float32, height : Float32) : Status
    fun close_path_figure = GdipClosePathFigure(path : Void*) : Status
    fun fill_path = GdipFillPath(graphics : Void*, brush : Void*, path : Void*) : Status
    fun draw_path = GdipDrawPath(graphics : Void*, pen : Void*, path : Void*) : Status
    fun draw_line = GdipDrawLine(graphics : Void*, pen : Void*, x1 : Float32, y1 : Float32, x2 : Float32, y2 : Float32) : Status
    fun draw_arc = GdipDrawArc(graphics : Void*, pen : Void*, x : Float32, y : Float32, width : Float32, height : Float32, start_angle : Float32, sweep_angle : Float32) : Status

    fun create_font_family_from_name = GdipCreateFontFamilyFromName(name : UInt16*, collection : Void*, family : Void**) : Status
    fun get_generic_font_family_sans_serif = GdipGetGenericFontFamilySansSerif(family : Void**) : Status
    fun delete_font_family = GdipDeleteFontFamily(family : Void*) : Status
    fun get_cell_ascent = GdipGetCellAscent(family : Void*, style : Int32, ascent : UInt16*) : Status
    fun get_em_height = GdipGetEmHeight(family : Void*, style : Int32, height : UInt16*) : Status
    fun create_font = GdipCreateFont(family : Void*, em_size : Float32, style : Int32, unit : Int32, font : Void**) : Status
    fun delete_font = GdipDeleteFont(font : Void*) : Status

    fun string_format_get_generic_typographic = GdipStringFormatGetGenericTypographic(format : Void**) : Status
    fun clone_string_format = GdipCloneStringFormat(format : Void*, clone : Void**) : Status
    fun get_string_format_flags = GdipGetStringFormatFlags(format : Void*, flags : Int32*) : Status
    fun set_string_format_flags = GdipSetStringFormatFlags(format : Void*, flags : Int32) : Status
    fun delete_string_format = GdipDeleteStringFormat(format : Void*) : Status

    fun draw_string = GdipDrawString(graphics : Void*, string : UInt16*, length : Int32, font : Void*, layout : RectF*, format : Void*, brush : Void*) : Status
    fun measure_string = GdipMeasureString(graphics : Void*, string : UInt16*, length : Int32, font : Void*, layout : RectF*, format : Void*, bounding_box : RectF*, codepoints_fitted : Int32*, lines_filled : Int32*) : Status
  end

  # GDI+ で描く Canvas 実装。PC（Windows）版が使う。
  #
  # Frame 版の CairoCanvas と同じ抽象を実装し、同じ画面（view.cr）を描く。
  # 描く先は自前で確保したバイト列である。GDI+ のビットマップにその領域を使わせ、描いたあとで並びを RGBA へ直す。
  #
  # 文字は GDI+ の文字列描画で描く。書体に無い字は、Windows のフォントリンクが別の書体で補う。
  class GdiplusCanvas < Canvas
    Log = ::Log.for("dashboard")

    # 書体が見つからないときに使う名前の既定。日本語の Windows に入っている。
    FONT_FAMILY = "Yu Gothic UI"

    # PNG のエンコーダーの CLSID（{557CF406-1A04-11D3-9A73-0000F81EF32E}）。GDI+ に最初から入っている。
    PNG_ENCODER = LibGdiplus::Guid.new(
      data1: 0x557CF406_u32, data2: 0x1A04_u16, data3: 0x11D3_u16,
      data4: StaticArray[0x9A_u8, 0x73_u8, 0x00_u8, 0x00_u8, 0xF8_u8, 0x1E_u8, 0xF3_u8, 0x2E_u8])

    @@started = false
    @@start_failed = false

    # GDI+ を使い始める。プロセスで 1 回だけ行い、終了まで閉じない。
    def self.start : Bool
      return true if @@started
      return false if @@start_failed

      input = LibGdiplus::StartupInput.new(gdiplus_version: 1_u32)
      token = LibC::SizeT.new(0)
      status = LibGdiplus.startup(pointerof(token), pointerof(input), Pointer(Void).null)
      if status == LibGdiplus::OK
        @@started = true
      else
        @@start_failed = true
        Log.error { "GDI+ を使い始められなかったため、ダッシュボードを出さない (#{status})" }
      end
      @@started
    end

    # 描画先を作る。GDI+ を使えなければ nil を返す。
    #
    # width と height は、描く側が使う座標の大きさである。画素は縦横とも scale 倍の数だけ持つ。
    # SteamVR のダッシュボードは画面を大きく引き伸ばして見せるので、座標と同じ数の画素では字の輪郭がにじむ。
    # scale を 2 にすると、同じ配置のまま 4 倍の画素で描く。
    def self.create(width : Int32, height : Int32, scale : Int32 = 1) : GdiplusCanvas?
      return nil unless start
      return nil unless scale >= 1

      pixel_width = width * scale
      pixel_height = height * scale
      pixels = Bytes.new(pixel_width * pixel_height * 4)
      bitmap = Pointer(Void).null
      status = LibGdiplus.create_bitmap_from_scan0(
        pixel_width, pixel_height, pixel_width * 4, LibGdiplus::PIXEL_FORMAT_32BPP_ARGB, pixels.to_unsafe, pointerof(bitmap))
      return failed("GdipCreateBitmapFromScan0", status) unless status == LibGdiplus::OK

      graphics = Pointer(Void).null
      status = LibGdiplus.get_image_graphics_context(bitmap, pointerof(graphics))
      unless status == LibGdiplus::OK
        LibGdiplus.dispose_image(bitmap)
        return failed("GdipGetImageGraphicsContext", status)
      end

      format = string_format
      unless format
        LibGdiplus.delete_graphics(graphics)
        LibGdiplus.dispose_image(bitmap)
        return nil
      end
      new(width, height, scale, pixels, bitmap, graphics, format)
    end

    # 文字の配置の決まり。
    #
    # 既定の決まりは、文字列の前後に余白を足して測る。そのままでは右揃えと幅の計算がずれる。
    # 余白を足さない決まり（GenericTypographic）を写し、末尾の空白を数えることと、折り返さないことを足す。
    private def self.string_format : Void*?
      generic = Pointer(Void).null
      status = LibGdiplus.string_format_get_generic_typographic(pointerof(generic))
      return failed("GdipStringFormatGetGenericTypographic", status) unless status == LibGdiplus::OK

      format = Pointer(Void).null
      status = LibGdiplus.clone_string_format(generic, pointerof(format))
      return failed("GdipCloneStringFormat", status) unless status == LibGdiplus::OK

      flags = 0
      LibGdiplus.get_string_format_flags(format, pointerof(flags))
      LibGdiplus.set_string_format_flags(
        format, flags | LibGdiplus::FORMAT_MEASURE_TRAILING_SPACES | LibGdiplus::FORMAT_NO_WRAP)
      format
    end

    private def self.failed(operation : String, status : Int32) : Nil
      Log.error { "#{operation} が失敗した (#{status})" }
      nil
    end

    getter width : Int32
    getter height : Int32

    def pixel_width : Int32
      @width * @scale
    end

    def pixel_height : Int32
      @height * @scale
    end

    protected def initialize(@width : Int32, @height : Int32, @scale : Int32, @pixels : Bytes, @bitmap : Void*, @graphics : Void*, @format : Void*)
      @family = Pointer(Void).null
      # @family が GDI+ の共有の書体（既定のサンセリフ）か。共有のものは解放しない。
      @family_shared = false
      @family_name = nil.as(String?)
      self.font_family = FONT_FAMILY
      LibGdiplus.set_smoothing_mode(@graphics, LibGdiplus::SMOOTHING_ANTI_ALIAS)
      LibGdiplus.set_text_rendering_hint(@graphics, LibGdiplus::TEXT_ANTI_ALIAS_GRID_FIT)
      LibGdiplus.set_pixel_offset_mode(@graphics, LibGdiplus::PIXEL_OFFSET_HALF)
      # 以後に渡す座標、字の大きさ、線の太さを、まとめて scale 倍にして描かせる。
      unless @scale == 1
        LibGdiplus.scale_world_transform(@graphics, @scale.to_f32, @scale.to_f32, LibGdiplus::MATRIX_ORDER_PREPEND)
      end
    end

    def finalize
      release_family
      LibGdiplus.delete_string_format(@format)
      LibGdiplus.delete_graphics(@graphics)
      LibGdiplus.dispose_image(@bitmap)
    end

    def clear(color : Color) : Nil
      LibGdiplus.graphics_clear(@graphics, argb(color))
    end

    def fill_rect(x : Float64, y : Float64, w : Float64, h : Float64, color : Color, radius : Float64 = 0.0) : Nil
      with_path(x, y, w, h, radius) do |path|
        with_brush(color) { |brush| LibGdiplus.fill_path(@graphics, brush, path) }
      end
    end

    def stroke_rect(x : Float64, y : Float64, w : Float64, h : Float64, color : Color, radius : Float64 = 0.0, line : Float64 = 2.0) : Nil
      # 線の中心を枠の内側へ半分ずらし、塗った四角と同じ外形に収める。
      inset = line / 2
      with_path(x + inset, y + inset, w - line, h - line, Math.max(radius - inset, 0.0)) do |path|
        with_pen(color, line) { |pen| LibGdiplus.draw_path(@graphics, pen, path) }
      end
    end

    def line(x1 : Float64, y1 : Float64, x2 : Float64, y2 : Float64, color : Color, width : Float64 = 2.0) : Nil
      with_pen(color, width) do |pen|
        LibGdiplus.draw_line(@graphics, pen, x1.to_f32, y1.to_f32, x2.to_f32, y2.to_f32)
      end
    end

    # GDI+ の角度は度で、0 が右、時計回りに増える。向きは Canvas の決まりと同じである。
    def arc(cx : Float64, cy : Float64, radius : Float64, from : Float64, to : Float64, color : Color, width : Float64 = 2.0) : Nil
      with_pen(color, width) do |pen|
        LibGdiplus.draw_arc(
          @graphics, pen, (cx - radius).to_f32, (cy - radius).to_f32, (radius * 2).to_f32, (radius * 2).to_f32,
          degrees(from), degrees(to - from))
      end
    end

    def text(x : Float64, y : Float64, text : String, size : Float64, color : Color, bold : Bool = false, align : Align = Align::Left) : Nil
      return if text.empty?

      with_font(size, bold) do |font, style|
        utf16 = text.to_utf16
        left = case align
               in .left?   then x
               in .center? then x - measure(utf16, font) / 2
               in .right?  then x - measure(utf16, font)
               end
        # 縦は字の大きさから中心を決める。字ごとの高さで合わせると、行ごとに位置がずれる。
        # 基準線の位置は CairoCanvas と同じにし、GDI+ が受け取る「行の上端」へ直す。
        baseline = y + size * 0.36
        layout = LibGdiplus::RectF.new(x: left.to_f32, y: (baseline - ascent(size, style)).to_f32, width: 0_f32, height: 0_f32)
        with_brush(color) do |brush|
          LibGdiplus.draw_string(@graphics, utf16.to_unsafe, utf16.size, font, pointerof(layout), @format, brush)
        end
      end
    end

    def text_width(text : String, size : Float64, bold : Bool = false) : Float64
      return 0.0 if text.empty?

      width = 0.0
      with_font(size, bold) { |font, _| width = measure(text.to_utf16, font) }
      width
    end

    def rgba : Bytes
      LibGdiplus.flush(@graphics, LibGdiplus::FLUSH_SYNC)
      pixels = Bytes.new(@pixels.size)
      source = @pixels.to_unsafe
      target = pixels.to_unsafe
      (pixel_width * pixel_height).times do |index|
        offset = index * 4
        # B、G、R、A の順を R、G、B、A へ直す。色は乗算済みでないので、値はそのまま写す。
        target[offset] = source[offset + 2]
        target[offset + 1] = source[offset + 1]
        target[offset + 2] = source[offset]
        target[offset + 3] = source[offset + 3]
      end
      pixels
    end

    # PNG へ書き出す。SteamVR なしで画面を確かめるために使う。
    def write_png(path : String) : Bool
      LibGdiplus.flush(@graphics, LibGdiplus::FLUSH_SYNC)
      encoder = PNG_ENCODER
      LibGdiplus.save_image_to_file(@bitmap, path.to_utf16.to_unsafe, pointerof(encoder), Pointer(Void).null) == LibGdiplus::OK
    end

    private def argb(color : Color) : UInt32
      channel = ->(value : Float64) { (value * 255).round.clamp(0.0, 255.0).to_u32 }
      (channel.call(color.a) << 24) | (channel.call(color.r) << 16) | (channel.call(color.g) << 8) | channel.call(color.b)
    end

    private def degrees(radians : Float64) : Float32
      (radians * 180 / Math::PI).to_f32
    end

    private def with_brush(color : Color, & : Void* ->) : Nil
      brush = Pointer(Void).null
      return unless LibGdiplus.create_solid_fill(argb(color), pointerof(brush)) == LibGdiplus::OK
      begin
        yield brush
      ensure
        LibGdiplus.delete_brush(brush)
      end
    end

    private def with_pen(color : Color, width : Float64, & : Void* ->) : Nil
      pen = Pointer(Void).null
      return unless LibGdiplus.create_pen1(argb(color), width.to_f32, LibGdiplus::UNIT_WORLD, pointerof(pen)) == LibGdiplus::OK
      begin
        yield pen
      ensure
        LibGdiplus.delete_pen(pen)
      end
    end

    # 角を丸めた四角の輪郭を作る。
    private def with_path(x : Float64, y : Float64, w : Float64, h : Float64, radius : Float64, & : Void* ->) : Nil
      path = Pointer(Void).null
      return unless LibGdiplus.create_path(LibGdiplus::FILL_ALTERNATE, pointerof(path)) == LibGdiplus::OK
      begin
        r = Math.min(radius, Math.min(w, h) / 2)
        if r <= 0
          LibGdiplus.add_path_rectangle(path, x.to_f32, y.to_f32, w.to_f32, h.to_f32)
        else
          d = (r * 2).to_f32
          LibGdiplus.add_path_arc(path, (x + w - r * 2).to_f32, y.to_f32, d, d, 270_f32, 90_f32)
          LibGdiplus.add_path_arc(path, (x + w - r * 2).to_f32, (y + h - r * 2).to_f32, d, d, 0_f32, 90_f32)
          LibGdiplus.add_path_arc(path, x.to_f32, (y + h - r * 2).to_f32, d, d, 90_f32, 90_f32)
          LibGdiplus.add_path_arc(path, x.to_f32, y.to_f32, d, d, 180_f32, 90_f32)
          LibGdiplus.close_path_figure(path)
        end
        yield path
      ensure
        LibGdiplus.delete_path(path)
      end
    end

    # 書体を用意して渡す。太字を持たない書体では、太字を諦めて並の太さで描く。
    private def with_font(size : Float64, bold : Bool, & : Void*, Int32 ->) : Nil
      family = resolve_family
      return if family.null?

      styles = bold ? [LibGdiplus::FONT_STYLE_BOLD, LibGdiplus::FONT_STYLE_REGULAR] : [LibGdiplus::FONT_STYLE_REGULAR]
      styles.each do |style|
        font = Pointer(Void).null
        next unless LibGdiplus.create_font(family, size.to_f32, style, LibGdiplus::UNIT_PIXEL, pointerof(font)) == LibGdiplus::OK
        begin
          yield font, style
        ensure
          LibGdiplus.delete_font(font)
        end
        return
      end
    end

    # font_family を、試す順の書体の名前へ分ける。
    #
    # font_family には、書体の名前をコンマで区切って並べられる。Windows の版によって入っている書体が違うので、
    # 読みやすい書体を先に書き、どの版にもある書体を後ろに書く。
    def self.font_candidates(font_family : String) : Array(String)
      font_family.split(',').map(&.strip).reject(&.empty?)
    end

    # font_family の名前から書体を引く。名前が変わったときだけ引き直す。
    # 並べた名前を前から順に試し、最初に見つかった書体を使う。
    # どれも見つからなければ、GDI+ の既定のサンセリフを使う。
    private def resolve_family : Void*
      return @family if @family_name == font_family

      release_family
      @family_name = font_family
      family = Pointer(Void).null
      GdiplusCanvas.font_candidates(font_family).each do |name|
        next unless LibGdiplus.create_font_family_from_name(name.to_utf16.to_unsafe, Pointer(Void).null, pointerof(family)) == LibGdiplus::OK
        @family = family
        return family
      end

      Log.warn { "書体 #{font_family} が見つからないため、既定の書体で描く" }
      if LibGdiplus.get_generic_font_family_sans_serif(pointerof(family)) == LibGdiplus::OK
        @family = family
        @family_shared = true
      end
      @family
    end

    private def release_family : Nil
      LibGdiplus.delete_font_family(@family) unless @family.null? || @family_shared
      @family = Pointer(Void).null
      @family_shared = false
    end

    # 行の上端から基準線までの高さ。書体の設計上の値を、字の大きさへ換算する。
    private def ascent(size : Float64, style : Int32) : Float64
      cell = 0_u16
      em = 0_u16
      LibGdiplus.get_cell_ascent(@family, style, pointerof(cell))
      LibGdiplus.get_em_height(@family, style, pointerof(em))
      return size * 0.8 if em == 0
      size * cell / em
    end

    private def measure(utf16 : Slice(UInt16), font : Void*) : Float64
      layout = LibGdiplus::RectF.new(x: 0_f32, y: 0_f32, width: 0_f32, height: 0_f32)
      box = LibGdiplus::RectF.new(x: 0_f32, y: 0_f32, width: 0_f32, height: 0_f32)
      status = LibGdiplus.measure_string(
        @graphics, utf16.to_unsafe, utf16.size, font, pointerof(layout), @format, pointerof(box),
        Pointer(Int32).null, Pointer(Int32).null)
      status == LibGdiplus::OK ? box.width.to_f64 : 0.0
    end
  end
end
