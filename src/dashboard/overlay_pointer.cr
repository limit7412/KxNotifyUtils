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
      mouse.call(handle, pointerof(scale))
    end

    # 溜まっているイベントを読み切り、押して離した位置だけを返す。
    def self.clicks(table : LibOpenVROverlay::IVROverlayFnTable*, handle : UInt64, height : Int32) : Array(Click)
      poll = Proc(UInt64, Void*, UInt32, Bool).new(table.value.poll_next_overlay_event, Pointer(Void).null)
      # 8 バイト境界に置く。Windows の VREvent_t は uint64 を含むので、その境界を前提に書き込まれる。
      buffer = uninitialized UInt64[8]
      bytes = Bytes.new(buffer.to_unsafe.as(UInt8*), EVENT_SIZE)
      found = [] of Click
      while poll.call(handle, buffer.to_unsafe.as(Void*), EVENT_SIZE.to_u32)
        click(bytes, DATA_OFFSET, height).try { |value| found << value }
      end
      found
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
