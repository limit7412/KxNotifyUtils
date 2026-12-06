require "log"
require "./texture_uploader"

module Dashboard
  # Direct3D 11 のうち、テクスチャを 1 枚作って書き換えるのに要る分だけの宣言。
  #
  # d3d11.dll は Windows が最初から持っている。配布物に足す DLL は無い。
  # デバイスとコンテキストは COM のオブジェクトで、メソッドは仮想関数テーブルの番号で呼ぶ。
  # 番号は d3d11.h の宣言の順である。
  @[Link("d3d11")]
  lib LibD3D11
    # D3D_DRIVER_TYPE_HARDWARE と D3D_DRIVER_TYPE_WARP
    DRIVER_TYPE_HARDWARE = 1
    DRIVER_TYPE_WARP     = 5
    # D3D11_CREATE_DEVICE_BGRA_SUPPORT
    CREATE_DEVICE_BGRA_SUPPORT = 0x20_u32
    # D3D11_SDK_VERSION
    SDK_VERSION = 7_u32

    # DXGI_FORMAT_R8G8B8A8_UNORM
    FORMAT_R8G8B8A8_UNORM = 28
    # D3D11_USAGE_DEFAULT と D3D11_USAGE_STAGING
    USAGE_DEFAULT = 0
    USAGE_STAGING = 3
    # D3D11_BIND_SHADER_RESOURCE と D3D11_BIND_RENDER_TARGET
    BIND_SHADER_RESOURCE = 0x08_u32
    BIND_RENDER_TARGET   = 0x20_u32
    # D3D11_CPU_ACCESS_READ
    CPU_ACCESS_READ = 0x20000_u32
    # D3D11_RESOURCE_MISC_SHARED。ほかのプロセス（SteamVR）から開けるテクスチャにする。
    RESOURCE_MISC_SHARED = 0x02_u32
    # D3D11_MAP_READ
    MAP_READ = 1

    # IUnknown::Release
    VTABLE_RELEASE = 2
    # ID3D11Device::CreateTexture2D
    VTABLE_DEVICE_CREATE_TEXTURE_2D = 5
    # ID3D11DeviceContext::Map、Unmap、CopyResource、UpdateSubresource、Flush
    VTABLE_CONTEXT_MAP                =  14
    VTABLE_CONTEXT_UNMAP              =  15
    VTABLE_CONTEXT_COPY_RESOURCE      =  47
    VTABLE_CONTEXT_UPDATE_SUBRESOURCE =  48
    VTABLE_CONTEXT_FLUSH              = 111

    # D3D11_TEXTURE2D_DESC
    struct Texture2DDesc
      width : UInt32
      height : UInt32
      mip_levels : UInt32
      array_size : UInt32
      format : Int32
      sample_count : UInt32
      sample_quality : UInt32
      usage : Int32
      bind_flags : UInt32
      cpu_access_flags : UInt32
      misc_flags : UInt32
    end

    # D3D11_MAPPED_SUBRESOURCE
    struct MappedSubresource
      data : UInt8*
      row_pitch : UInt32
      depth_pitch : UInt32
    end

    fun create_device = D3D11CreateDevice(
      adapter : Void*, driver_type : Int32, software : Void*, flags : UInt32,
      feature_levels : Int32*, feature_level_count : UInt32, sdk_version : UInt32,
      device : Void**, feature_level : Int32*, context : Void**,
    ) : Int32
  end

  # Direct3D 11 のテクスチャを 1 枚持ち、画素を書き換える TextureUploader 実装。PC（Windows）版が使う。
  #
  # デバイスは最初に載せるときに作る。作れなければ以後は nil を返し、呼び出し側は画素をそのまま渡す方法へ戻る。
  class D3D11Texture < TextureUploader
    Log = ::Log.for("dashboard")

    # 試すドライバーの種類。既定では GPU だけを使う。
    #
    # ソフトウェア実装（WARP）のテクスチャは、GPU で動く SteamVR からは開けない。
    # WARP を足すのは、GPU の無い CI で読み書きを確かめるときだけである。
    def initialize(@driver_types : Array(Int32) = [LibD3D11::DRIVER_TYPE_HARDWARE])
      @device = Pointer(Void).null
      @context = Pointer(Void).null
      @texture = Pointer(Void).null
      @width = 0
      @height = 0
      @failed = false
    end

    def finalize
      release(@texture)
      release(@context)
      release(@device)
    end

    def upload(pixels : Bytes, width : Int32, height : Int32) : Void*?
      return nil if @failed
      return nil unless pixels.size == width * height * 4
      return nil unless prepare(width, height)

      update = Proc(Void*, Void*, UInt32, Void*, UInt8*, UInt32, UInt32, Nil).new(
        method(@context, LibD3D11::VTABLE_CONTEXT_UPDATE_SUBRESOURCE), Pointer(Void).null)
      update.call(@context, @texture, 0_u32, Pointer(Void).null, pixels.to_unsafe, (width * 4).to_u32, 0_u32)
      # 書き換えを GPU へ送り切る。送り切る前に SteamVR が読むと、前の画面のままになる。
      Proc(Void*, Nil).new(method(@context, LibD3D11::VTABLE_CONTEXT_FLUSH), Pointer(Void).null).call(@context)
      @texture
    end

    # テクスチャの中身を読み戻す。載せた画素がそのまま入っているかを spec で確かめるために使う。
    def read_back : Bytes?
      return nil if @texture.null?

      staging = create_texture(@width, @height, LibD3D11::USAGE_STAGING, 0_u32, LibD3D11::CPU_ACCESS_READ, 0_u32)
      return nil unless staging
      begin
        Proc(Void*, Void*, Void*, Nil).new(method(@context, LibD3D11::VTABLE_CONTEXT_COPY_RESOURCE), Pointer(Void).null)
          .call(@context, staging, @texture)
        mapped = LibD3D11::MappedSubresource.new
        map = Proc(Void*, Void*, UInt32, Int32, UInt32, LibD3D11::MappedSubresource*, Int32).new(
          method(@context, LibD3D11::VTABLE_CONTEXT_MAP), Pointer(Void).null)
        return nil if map.call(@context, staging, 0_u32, LibD3D11::MAP_READ, 0_u32, pointerof(mapped)) < 0

        pixels = Bytes.new(@width * @height * 4)
        @height.times do |row|
          (mapped.data + row * mapped.row_pitch).copy_to(pixels.to_unsafe + row * @width * 4, @width * 4)
        end
        Proc(Void*, Void*, UInt32, Nil).new(method(@context, LibD3D11::VTABLE_CONTEXT_UNMAP), Pointer(Void).null)
          .call(@context, staging, 0_u32)
        pixels
      ensure
        release(staging)
      end
    end

    # デバイスと、指定の大きさのテクスチャを用意する。
    private def prepare(width : Int32, height : Int32) : Bool
      return false unless open_device
      return true if !@texture.null? && @width == width && @height == height

      release(@texture)
      @texture = Pointer(Void).null
      texture = create_texture(
        width, height, LibD3D11::USAGE_DEFAULT,
        LibD3D11::BIND_SHADER_RESOURCE | LibD3D11::BIND_RENDER_TARGET, 0_u32, LibD3D11::RESOURCE_MISC_SHARED)
      unless texture
        @failed = true
        return false
      end
      @texture = texture
      @width = width
      @height = height
      true
    end

    private def open_device : Bool
      return true unless @device.null?

      result = 0
      @driver_types.each do |driver_type|
        device = Pointer(Void).null
        context = Pointer(Void).null
        level = 0
        result = LibD3D11.create_device(
          Pointer(Void).null, driver_type, Pointer(Void).null, LibD3D11::CREATE_DEVICE_BGRA_SUPPORT,
          Pointer(Int32).null, 0_u32, LibD3D11::SDK_VERSION, pointerof(device), pointerof(level), pointerof(context))
        next if result < 0

        @device = device
        @context = context
        return true
      end

      @failed = true
      Log.warn { "Direct3D 11 のデバイスを作れなかった (0x#{result.to_u32!.to_s(16)})" }
      false
    end

    private def create_texture(width : Int32, height : Int32, usage : Int32, bind : UInt32, cpu_access : UInt32, misc : UInt32) : Void*?
      desc = LibD3D11::Texture2DDesc.new(
        width: width.to_u32, height: height.to_u32, mip_levels: 1_u32, array_size: 1_u32,
        format: LibD3D11::FORMAT_R8G8B8A8_UNORM, sample_count: 1_u32, sample_quality: 0_u32,
        usage: usage, bind_flags: bind, cpu_access_flags: cpu_access, misc_flags: misc)
      texture = Pointer(Void).null
      create = Proc(Void*, LibD3D11::Texture2DDesc*, Void*, Void**, Int32).new(
        method(@device, LibD3D11::VTABLE_DEVICE_CREATE_TEXTURE_2D), Pointer(Void).null)
      result = create.call(@device, pointerof(desc), Pointer(Void).null, pointerof(texture))
      if result < 0
        Log.warn { "Direct3D 11 のテクスチャを作れなかった (0x#{result.to_u32!.to_s(16)})" }
        return nil
      end
      texture
    end

    # COM のオブジェクトから、仮想関数テーブルの index 番目の関数を取り出す。
    private def method(object : Void*, index : Int32) : Void*
      object.as(Void***).value[index]
    end

    private def release(object : Void*) : Nil
      return if object.null?
      Proc(Void*, UInt32).new(method(object, LibD3D11::VTABLE_RELEASE), Pointer(Void).null).call(object)
    end
  end
end
