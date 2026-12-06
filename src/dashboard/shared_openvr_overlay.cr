require "log"
require "./openvr_ffi"
require "./overlay_pointer"
require "./overlay_repository"
require "./texture_uploader"

module Dashboard
  # すでに初期化してある OpenVR の接続を借りて、ダッシュボードのタブを出す実装。PC（Windows）版が使う。
  #
  # PC 版は、SteamVR への登録と終了の検知のために OpenVR を初期化している（SteamVR::OpenVRRepository）。
  # OpenVR の初期化はプロセスに 1 つであり、ここでもう 1 つ初期化するわけにはいかない。
  # そのため、接続の持ち主から IVROverlay の FnTable だけを受け取る。
  # 接続を開くことも閉じることもしない。
  #
  # Frame 版の OpenVROverlay は、ほかに OpenVR を使う箇所が無いので、自分で初期化から行う。
  class SharedOpenVROverlay < OverlayRepository
    Log = ::Log.for("dashboard")

    IVROVERLAY_VERSION = "IVROverlay_028"

    # connected は、接続の持ち主が OpenVR を初期化できているかを返す。
    # session は、初期化し直すたびに変わる番号を返す。前の接続で受け取った FnTable を使い続けないために見る。
    # interface は、インターフェースの版の名前から FnTable を返す。SteamVR がその版を持たなければ null を返す。
    #
    # texture を渡すと、画面をテクスチャとして渡す。渡さなければ画素をそのまま渡す。
    def initialize(
      @connected : -> Bool, @session : -> Int64, @interface : String -> Void*,
      @texture : TextureUploader? = nil,
    )
      @overlay = Pointer(LibOpenVROverlay::IVROverlayFnTable).null
      # 直前に作ったタブのアイコンのハンドル。タブを消すと SteamVR がアイコンも消す。
      @thumbnail = LibOpenVROverlay::OVERLAY_HANDLE_INVALID
      @opened_session = 0_i64
      @unsupported_session = nil.as(Int64?)
    end

    def opened? : Bool
      !@overlay.null? && @connected.call && @session.call == @opened_session
    end

    def open : Bool
      return true if opened?

      @overlay = Pointer(LibOpenVROverlay::IVROverlayFnTable).null
      return false unless @connected.call

      session = @session.call
      # 版が合わないことは、同じ接続の間は変わらない。繰り返し確かめてログを埋めない。
      return false if @unsupported_session == session

      table = @interface.call(IVROVERLAY_VERSION).as(LibOpenVROverlay::IVROverlayFnTable*)
      if table.null?
        @unsupported_session = session
        Log.error { "SteamVR が #{IVROVERLAY_VERSION} に対応していないため、ダッシュボードを出さない" }
        return false
      end

      @overlay = table
      @opened_session = session
      true
    end

    # FnTable を手放すだけにする。接続は持ち主のもので、ここでは閉じない。
    def close : Nil
      @overlay = Pointer(LibOpenVROverlay::IVROverlayFnTable).null
    end

    # 前の接続で作ったものが SteamVR に残っていると、同じキーでは作れない（KeyInUse）。
    # そのときは残っているものを消して 1 回だけ作り直す。
    def create_dashboard(key : String, name : String, width_m : Float32) : UInt64?
      return nil unless opened?

      create = Proc(UInt8*, UInt8*, UInt64*, UInt64*, Int32).new(@overlay.value.create_dashboard_overlay, Pointer(Void).null)
      main = LibOpenVROverlay::OVERLAY_HANDLE_INVALID
      thumbnail = LibOpenVROverlay::OVERLAY_HANDLE_INVALID
      error = create.call(key.to_unsafe, name.to_unsafe, pointerof(main), pointerof(thumbnail))
      if error == LibOpenVROverlay::OVERLAY_ERROR_KEY_IN_USE
        find = Proc(UInt8*, UInt64*, Int32).new(@overlay.value.find_overlay, Pointer(Void).null)
        stale = LibOpenVROverlay::OVERLAY_HANDLE_INVALID
        destroy(stale) if find.call(key.to_unsafe, pointerof(stale)) == LibOpenVROverlay::ERROR_NONE
        error = create.call(key.to_unsafe, name.to_unsafe, pointerof(main), pointerof(thumbnail))
      end
      return nil unless check("CreateDashboardOverlay", error)

      width = Proc(UInt64, Float32, Int32).new(@overlay.value.set_overlay_width_in_meters, Pointer(Void).null)
      check("SetOverlayWidthInMeters", width.call(main, width_m))
      @thumbnail = thumbnail
      main
    end

    def destroy(handle : UInt64) : Nil
      return unless opened?

      Proc(UInt64, Int32).new(@overlay.value.hide_overlay, Pointer(Void).null).call(handle)
      Proc(UInt64, Int32).new(@overlay.value.destroy_overlay, Pointer(Void).null).call(handle)
      @thumbnail = LibOpenVROverlay::OVERLAY_HANDLE_INVALID
    end

    # 画面を渡す。
    #
    # 画素をそのまま渡す SetOverlayRaw は、渡し直すたびにタブが 1 フレームほど消える。
    # PC 版の画面は計測値が変わるたびに描き直すので、そのままでは数秒おきにちらつく。
    # そこで、同じテクスチャを書き換えて SetOverlayTexture で渡す。
    # テクスチャを作れないときと、SteamVR が受け取らなかったときは、以後は画素をそのまま渡す。
    def set_raw(handle : UInt64, pixels : Bytes, width : Int32, height : Int32) : Bool
      return false unless opened?
      return false unless pixels.size == width * height * 4
      return true if set_texture(handle, pixels, width, height)

      call = Proc(UInt64, Void*, UInt32, UInt32, UInt32, Int32).new(@overlay.value.set_overlay_raw, Pointer(Void).null)
      check("SetOverlayRaw", call.call(handle, pixels.to_unsafe.as(Void*), width.to_u32, height.to_u32, 4_u32))
    end

    def set_thumbnail(pixels : Bytes, width : Int32, height : Int32) : Bool
      return false unless opened?
      return false if @thumbnail == LibOpenVROverlay::OVERLAY_HANDLE_INVALID
      return false unless pixels.size == width * height * 4

      call = Proc(UInt64, Void*, UInt32, UInt32, UInt32, Int32).new(@overlay.value.set_overlay_raw, Pointer(Void).null)
      check("SetOverlayRaw", call.call(@thumbnail, pixels.to_unsafe.as(Void*), width.to_u32, height.to_u32, 4_u32))
    end

    def enable_pointer(handle : UInt64, width : Int32, height : Int32) : Bool
      return false unless opened?

      check("SetOverlayInputMethod / SetOverlayMouseScale", OverlayPointer.enable(@overlay, handle, width, height))
    end

    def input(handle : UInt64, height : Int32) : Input
      return Input.new([] of Click) unless opened?

      OverlayPointer.input(@overlay, handle, height)
    end

    def show_keyboard(handle : UInt64, description : String, text : String, multiline : Bool) : Bool
      return false unless opened?

      check("ShowKeyboardForOverlay", OverlayPointer.show_keyboard(@overlay, handle, description, text, multiline))
    end

    def visible?(handle : UInt64) : Bool
      return false unless opened?

      Proc(UInt64, Bool).new(@overlay.value.is_overlay_visible, Pointer(Void).null).call(handle)
    end

    # 終了のイベントは接続の持ち主が読み、SteamVR へ答える。
    # ここでも読むと、持ち主が読むはずのイベントを先に取り出してしまう。
    def quit_requested? : Bool
      false
    end

    private def set_texture(handle : UInt64, pixels : Bytes, width : Int32, height : Int32) : Bool
      uploader = @texture
      return false unless uploader

      if resource = uploader.upload(pixels, width, height)
        texture = LibOpenVROverlay::Texture.new(
          handle: resource, type: LibOpenVROverlay::TEXTURE_TYPE_DIRECTX, color_space: LibOpenVROverlay::COLOR_SPACE_GAMMA)
        call = Proc(UInt64, LibOpenVROverlay::Texture*, Int32).new(@overlay.value.set_overlay_texture, Pointer(Void).null)
        error = call.call(handle, pointerof(texture))
        return true if error == LibOpenVROverlay::ERROR_NONE
        Log.warn { "SetOverlayTexture が失敗した (#{error})。以後は画素をそのまま渡す" }
      else
        Log.warn { "テクスチャを用意できなかった。以後は画素をそのまま渡す" }
      end
      @texture = nil
      false
    end

    private def check(operation : String, error : Int32) : Bool
      return true if error == LibOpenVROverlay::ERROR_NONE
      Log.error { "#{operation} が失敗した (#{error})" }
      false
    end
  end
end
