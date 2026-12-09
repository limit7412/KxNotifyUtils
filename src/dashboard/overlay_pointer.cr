require "./openvr_ffi"
require "./overlay_repository"

module Dashboard
  # レーザーでの操作を IVROverlay から受け取る手順。
  #
  # Frame 版（openvr_overlay.cr）と PC 版（shared_openvr_overlay.cr）は FnTable の手に入れ方が違うだけで、
  # ここから先の呼び出しは同じである。両方がここを使う。
  #
  # 読むのはオーバーレイごとのイベント（PollNextOverlayEvent）である。
  # PC 版では SteamVR 連携が IVRSystem のイベントを読んでいるが、列が別なので取り合いにはならない。
  module OverlayPointer
    # VREvent_t の大きさと、その中で data が始まる位置。
    #
    # openvr_capi.h は Windows 以外で 4 バイト境界に詰める。data は 12 バイト目から始まり、全体は 60 バイトになる。
    # Windows では詰めないので、uint64 を含む data は 8 バイト境界へ寄り、16 バイト目から始まって全体は 64 バイトになる。
    {% if flag?(:windows) %}
      EVENT_SIZE  = 64
      DATA_OFFSET = 16
    {% else %}
      EVENT_SIZE  = 60
      DATA_OFFSET = 12
    {% end %}

    # レーザーの当たった位置をマウスのイベントとして受け取り、座標を画素で受け取るようにする。
    def self.enable(table : LibOpenVROverlay::IVROverlayFnTable*, handle : UInt64, width : Int32, height : Int32) : Int32
      input = Proc(UInt64, Int32, Int32).new(table.value.set_overlay_input_method, Pointer(Void).null)
      error = input.call(handle, LibOpenVROverlay::OVERLAY_INPUT_METHOD_MOUSE)
      return error unless error == LibOpenVROverlay::ERROR_NONE

      scale = LibOpenVROverlay::HmdVector2.new
      scale.v = StaticArray[width.to_f32, height.to_f32]
      mouse = Proc(UInt64, LibOpenVROverlay::HmdVector2*, Int32).new(table.value.set_overlay_mouse_scale, Pointer(Void).null)
      error = mouse.call(handle, pointerof(scale))
      return error unless error == LibOpenVROverlay::ERROR_NONE

      # スティックやタッチパッドで送る操作も受け取る。受け取れなくても、画面のボタンで送れるので、失敗は返さない。
      flag = Proc(UInt64, Int32, Bool, Int32).new(table.value.set_overlay_flag, Pointer(Void).null)
      flag.call(handle, LibOpenVROverlay::OVERLAY_FLAG_SEND_VR_DISCRETE_SCROLL_EVENTS, true)
      LibOpenVROverlay::ERROR_NONE
    end

    # ダッシュボードの下に並ぶアイコンへポインタを合わせたとき、SteamVR に「閉じる」のボタンを出させる。
    # 押されると VREvent_OverlayClosed がこのオーバーレイへ届く。
    def self.enable_close(table : LibOpenVROverlay::IVROverlayFnTable*, handle : UInt64) : Int32
      flag = Proc(UInt64, Int32, Bool, Int32).new(table.value.set_overlay_flag, Pointer(Void).null)
      flag.call(handle, LibOpenVROverlay::OVERLAY_FLAG_ENABLE_CONTROL_BAR_CLOSE, true)
    end

    # キーボードで打てる文字数の上限。GetKeyboardText へ渡す領域の大きさでもある。
    KEYBOARD_MAX_CHARS = 4096

    # 溜まっているイベントを読み切り、レーザーの動きと、キーボードの結果と、「閉じる」が押されたかと、送った量を返す。
    def self.input(table : LibOpenVROverlay::IVROverlayFnTable*, handle : UInt64, height : Int32) : Input
      poll = Proc(UInt64, Void*, UInt32, Bool).new(table.value.poll_next_overlay_event, Pointer(Void).null)
      # 8 バイト境界に置く。Windows の VREvent_t は uint64 を含むので、その境界を前提に書き込まれる。
      buffer = uninitialized UInt64[8]
      bytes = Bytes.new(buffer.to_unsafe.as(UInt8*), EVENT_SIZE)
      found = [] of Click
      moved = [] of PointerEvent
      typed = nil.as(String?)
      closed = false
      overlay_closed = false
      scrolled = 0.0
      while poll.call(handle, buffer.to_unsafe.as(Void*), EVENT_SIZE.to_u32)
        case IO::ByteFormat::SystemEndian.decode(UInt32, bytes[0, 4])
        when LibOpenVROverlay::EVENT_KEYBOARD_DONE   then typed = keyboard_text(table)
        when LibOpenVROverlay::EVENT_KEYBOARD_CLOSED then closed = true
        when LibOpenVROverlay::EVENT_OVERLAY_CLOSED  then overlay_closed = true
        when LibOpenVROverlay::EVENT_SCROLL_DISCRETE then scrolled += scroll(bytes, DATA_OFFSET)
        else
          pointer(bytes, DATA_OFFSET, height).try do |event|
            moved << event
            found << Click.new(event.x, event.y) if event.kind.release?
          end
        end
      end
      Input.new(found, typed, closed, overlay_closed, scrolled, moved)
    end

    # イベント 1 つから、レーザーの動きを取り出す。ほかのイベントなら nil を返す。
    #
    # 位置の読み方は click と同じである。外へ出たイベントは位置を持たないので、種類だけを返す。
    def self.pointer(event : Bytes, data_offset : Int32, height : Int32) : PointerEvent?
      return nil if event.size < data_offset + 8

      kind =
        case IO::ByteFormat::SystemEndian.decode(UInt32, event[0, 4])
        when LibOpenVROverlay::EVENT_MOUSE_MOVE        then PointerKind::Move
        when LibOpenVROverlay::EVENT_MOUSE_BUTTON_DOWN then PointerKind::Press
        when LibOpenVROverlay::EVENT_MOUSE_BUTTON_UP   then PointerKind::Release
        when LibOpenVROverlay::EVENT_MOUSE_LEAVE       then PointerKind::Leave
        end
      return nil unless kind
      return PointerEvent.new(kind) if kind.leave?

      x = IO::ByteFormat::SystemEndian.decode(Float32, event[data_offset, 4]).to_f64
      y = IO::ByteFormat::SystemEndian.decode(Float32, event[data_offset + 4, 4]).to_f64
      # 壊れた位置（数でない、無限大）は読まない。掴んで送る量の計算へ入ると、整数へ直すところで落ちる。
      return nil unless x.finite? && y.finite?

      PointerEvent.new(kind, x, height - y)
    end

    # 送るイベント 1 つから、縦に送った量を取り出す。
    #
    # VREvent_Scroll_t は xdelta、ydelta の順の float である。縦だけを読む。
    # 壊れた値（数でない、無限大）は 0 として扱う。足し合わせた量が以後ずっと壊れたままになるのを避ける。
    def self.scroll(event : Bytes, data_offset : Int32) : Float64
      return 0.0 if event.size < data_offset + 8

      delta = IO::ByteFormat::SystemEndian.decode(Float32, event[data_offset + 4, 4]).to_f64
      delta.finite? ? delta : 0.0
    end

    # キーボードを、このオーバーレイに向けて出す。
    #
    # フラグは付けない。Minimal を付けると、打った文字が 1 字ずつのイベントで届き、SteamVR は文字を溜めない。
    # 付けなければ SteamVR が入力欄を持ち、完了を押したときにまとめて読める。
    def self.show_keyboard(
      table : LibOpenVROverlay::IVROverlayFnTable*, handle : UInt64, description : String, text : String, multiline : Bool,
    ) : Int32
      show = Proc(UInt64, Int32, Int32, UInt32, UInt8*, UInt32, UInt8*, UInt64, Int32).new(
        table.value.show_keyboard_for_overlay, Pointer(Void).null)
      line = multiline ? LibOpenVROverlay::TEXT_INPUT_MULTIPLE_LINES : LibOpenVROverlay::TEXT_INPUT_SINGLE_LINE
      show.call(
        handle, LibOpenVROverlay::TEXT_INPUT_MODE_NORMAL, line, 0_u32,
        description.to_unsafe, KEYBOARD_MAX_CHARS.to_u32, text.to_unsafe, 0_u64)
    end

    # キーボードに打ってある文字を読む。
    private def self.keyboard_text(table : LibOpenVROverlay::IVROverlayFnTable*) : String
      get = Proc(UInt8*, UInt32, UInt32).new(table.value.get_keyboard_text, Pointer(Void).null)
      # UTF-8 では 1 字が 4 バイトまでになる。終端の 1 バイトも足す。
      size = KEYBOARD_MAX_CHARS * 4 + 1
      buffer = Bytes.new(size)
      length = get.call(buffer.to_unsafe, size.to_u32)
      String.new(buffer[0, Math.min(length.to_i, size - 1)]).scrub
    end

    # イベント 1 つから、押して離した位置を取り出す。ほかのイベントなら nil を返す。
    #
    # VREvent_Mouse_t は x、y の順の float で、テクスチャの左下を原点にしている（openvr.h の注記）。
    # 画面は左上を原点にして描くので、縦を逆にする。
    def self.click(event : Bytes, data_offset : Int32, height : Int32) : Click?
      return nil if event.size < data_offset + 8

      type = IO::ByteFormat::SystemEndian.decode(UInt32, event[0, 4])
      return nil unless type == LibOpenVROverlay::EVENT_MOUSE_BUTTON_UP

      x = IO::ByteFormat::SystemEndian.decode(Float32, event[data_offset, 4])
      y = IO::ByteFormat::SystemEndian.decode(Float32, event[data_offset + 4, 4])
      Click.new(x.to_f64, height - y.to_f64)
    end
  end
end
