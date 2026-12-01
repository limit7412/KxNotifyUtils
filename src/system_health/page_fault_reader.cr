require "./ffi"
require "./page_fault_provider"

module SystemHealth
  # NtQuerySystemInformation からハードページフォールトの累計を読む PageFaultReader 実装。
  #
  # この呼び出しはカーネルが持つカウンタを写すだけで待ちが無く、主ループから直に呼べる。
  # パフォーマンスカウンタ（PDH）でも同じ値を取れるが、そちらは初回の取得で
  # カウンタの提供元を読み込むため、主ループの中では使えない。
  #
  # 読むのは SYSTEM_PERFORMANCE_INFORMATION の PageReadIoCount である。
  # ページを読むためにディスクへ出した読み取りの回数で、パフォーマンスモニターの
  # 「Memory\Page Reads/sec」の元になっている。
  class NtPageFaultReader < PageFaultReader
    # SystemPerformanceInformation。
    INFORMATION_CLASS = 2

    # 構造体の先頭から PageReadIoCount までのバイト数。
    #
    # 構造体は winternl.h では中身を伏せてあり、並びは公開されていない。
    # 先頭の 8 バイトの項目 4 つと、4 バイトの項目 13 個の後ろにあたる。
    PAGE_READ_IO_COUNT_OFFSET = 84

    # 渡すバッファの大きさ。構造体は Windows の版が上がると後ろへ伸びるため、余裕を持たせる。
    BUFFER_BYTES = 1024

    def read : UInt32?
      {% if flag?(:windows) %}
        # 8 バイト境界に揃えるため、UInt64 の並びで確保する。
        buffer = StaticArray(UInt64, 128).new(0_u64)
        written = 0_u32
        status = LibNtSysInfo.nt_query_system_information(
          INFORMATION_CLASS, buffer.to_unsafe.as(Void*), BUFFER_BYTES.to_u32, pointerof(written))
        return nil if status < 0
        return nil if written < PAGE_READ_IO_COUNT_OFFSET + sizeof(UInt32)

        (buffer.to_unsafe.as(UInt8*) + PAGE_READ_IO_COUNT_OFFSET).as(UInt32*).value
      {% else %}
        nil
      {% end %}
    end
  end
end
