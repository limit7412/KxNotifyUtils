module SystemHealth
  # 計測値の取得に使う Win32 API の宣言。
  lib LibSysInfo
    # MEMORYSTATUSEX。length には構造体の大きさを入れてから渡す。
    struct MemoryStatusEx
      length : UInt32
      memory_load : UInt32
      total_phys : UInt64
      avail_phys : UInt64
      total_page_file : UInt64
      avail_page_file : UInt64
      total_virtual : UInt64
      avail_virtual : UInt64
      avail_extended_virtual : UInt64
    end

    fun global_memory_status_ex = GlobalMemoryStatusEx(buffer : MemoryStatusEx*) : Int32
  end

  # ハードページフォールトの累計を読むための宣言。
  @[Link("ntdll")]
  lib LibNtSysInfo
    # 戻り値は NTSTATUS であり、負の値が失敗を表す。
    fun nt_query_system_information = NtQuerySystemInformation(
      information_class : Int32, information : Void*, length : UInt32, return_length : UInt32*,
    ) : Int32
  end
end
