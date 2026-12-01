require "json"
require "log"
require "./models"
require "./repository"

module SystemHealth
  # SteamVR のコンポジタのログから、GPU の処理待ちの失敗を数える。
  #
  # コンポジタは GPU の処理が時間内に終わらないと、ログに「Failed to wait for GPU work」を残す。
  # 異常終了した日のログでは、この行が終了前の 2 時間に 8 回出ていた。
  #
  # 数えるのは行ではなく、失敗のかたまりである。前の失敗の行から 60 秒以内に続いた行は、同じかたまりに入れる。
  # 失敗は数秒のうちに数行から数十行まとまって出る。実機のログでは 96 行が 21 のかたまりだった。
  # 行で数えると、1 度の引っかかりでしきい値を超える。SteamVR を閉じたときに出る数十行でも超える。
  #
  # 読むのはログの追記分だけである。開始した時点までに書かれていた内容は数えない。
  # 数えると、起動のたびに前の失敗で通知が出直す。
  #
  # 回数は、行を読んだ時刻を起点に数える。ログの行頭にある時刻は使わない。
  # 行頭の時刻は書式が SteamVR の版で変わりうるうえ、時計の修正で前後する。
  # ログの確認は計測値の確認と同じ間隔で行うため、読んだ時刻と書かれた時刻の差はその間隔に収まる。
  class VrCompositorLogProvider < MetricProvider
    Log = ::Log.for("system_health")

    PROVIDER_ID = "vrcompositor"

    LOG_FILE_NAME = "vrcompositor.txt"

    # 数える行に含まれる文字列。
    PATTERN = "Failed to wait for GPU work"

    # 前の失敗の行からこの時間が空いたら、別のかたまりとして数える。
    BURST_GAP = 60.seconds

    # 回数を数える時間の幅。辞書の settings.health.current.steamvr.gpu_wait_failures にも同じ値を書いてある。
    WINDOW = 60.minutes

    # 1 回の確認で読む上限。
    #
    # sample は主ループの中で呼ばれるため、読む量に上限を置く。
    # 追記がこれを超えていたら、古い側を読み飛ばす。
    MAX_READ_BYTES = 1024_i64 * 1024

    # 改行の来ない行を持ち越す上限。超えた行は捨てる。
    MAX_CARRY_BYTES = 64 * 1024

    # ログが見つからなかったとき、場所を探し直すまでの間隔。
    # SteamVR を入れていない PC で、確認のたびに設定ファイルを読みに行かないようにする。
    LOCATE_INTERVAL = 60.seconds

    # ログの場所を返す。見つからなければ nil を返す。
    #
    # SteamVR は置き場所を openvrpaths.vrpath の log 配列に書く。
    # 読めなければ Steam の既定のインストール先を試す。
    def self.locate(local_app_data : String?, program_files_x86 : String?) : String?
      directories = [] of String

      if local_app_data
        vrpath = File.join(local_app_data, "openvr", "openvrpaths.vrpath")
        if File.exists?(vrpath)
          begin
            JSON.parse(File.read(vrpath))["log"]?.try(&.as_a?).try &.each do |entry|
              entry.as_s?.try { |directory| directories << directory }
            end
          rescue ex
            Log.warn(exception: ex) { "openvrpaths.vrpath を読めなかった: #{vrpath}" }
          end
        end
      end
      directories << File.join(program_files_x86, "Steam", "logs") if program_files_x86

      directories.uniq.map { |directory| File.join(directory, LOG_FILE_NAME) }.find { |path| File.exists?(path) }
    end

    # locator はログの場所を返す。clock を受け取るのは、時間の幅を spec から確かめるためである。
    def initialize(@locator : Proc(String?), @clock : Proc(Time::Span) = -> { Time.monotonic })
      @path = nil.as(String?)
      @located_at = nil.as(Time::Span?)
      # 次に読み始める位置。まだログを見ていない間は nil である。
      @offset = nil.as(Int64?)
      # 前回の確認で見たログ。作り直されたかどうかを、ファイルの同一性で見分けるために持つ。
      @seen = nil.as(File::Info?)
      # 開始してから 1 回でも確認したか。最初の確認でだけ、既にある内容を読み飛ばす。
      @primed = false
      # 改行がまだ来ていない行の断片。
      @carry = ""
      # 失敗のかたまりが始まった時刻。古い順に並ぶ。
      @hits = Deque(Time::Span).new
      # 直近に失敗の行を読んだ時刻。次の行が同じかたまりに入るかを決める。
      @last_failure = nil.as(Time::Span?)
    end

    def provider_id : String
      PROVIDER_ID
    end

    # 止めている間の追記は数えない。次に開始したときは、その時点の末尾から読み直す。
    def stop : Nil
      @path = nil
      @located_at = nil
      @offset = nil
      @seen = nil
      @primed = false
      @carry = ""
      @hits.clear
      @last_failure = nil
    end

    def sample(samples : Hash(String, Float64)) : Nil
      now = @clock.call
      path = locate(now)
      info = path.try { |target| File.info?(target) }
      size = info.try(&.size)
      previous = @seen
      @seen = info
      first = !@primed
      @primed = true

      # ログが無い間は計測値を書かない。SteamVR を入れていない PC では、規則は「値が取れていない」になる。
      # 後からできたログは、全体が開始より後の追記である。先頭から読む。
      if path.nil? || info.nil? || size.nil?
        @offset = 0_i64
        @carry = ""
        return
      end

      offset = @offset
      if first || offset.nil?
        offset = first ? size : 0_i64
      elsif size < offset || (previous && !info.same_file?(previous))
        # SteamVR は起動のたびにログを作り直す。別のファイルに替わったか、短くなっていたら、
        # 新しいログとして先頭から読む。
        # 大きさだけで見分けると、次の確認までに前の読み取り位置を超えて書かれたログで、
        # 先頭からその位置までの失敗を数え落とす。
        offset = 0_i64
        @carry = ""
      end

      if size > offset
        if size - offset > MAX_READ_BYTES
          offset = size - MAX_READ_BYTES
          @carry = ""
        end
        chunk = read(path, offset, (size - offset).to_i32)
        offset += chunk.size
        record_failure(now) if count(chunk) > 0
      end
      @offset = offset

      while (oldest = @hits.first?) && now - oldest >= WINDOW
        @hits.shift
      end
      samples[Metric::STEAMVR_GPU_WAIT_FAILURES] = @hits.size.to_f64
      samples[Metric::STEAMVR_GPU_WAIT_WINDOW] = WINDOW.total_minutes
    end

    # 失敗の行を読んだことを記録する。前の行から間が空いていれば、新しいかたまりとして数える。
    #
    # 1 回の確認で読んだ行は、何行あっても同じ時刻に読んだものとして扱う。
    private def record_failure(now : Time::Span) : Nil
      last = @last_failure
      @hits.push(now) if last.nil? || now - last >= BURST_GAP
      @last_failure = now
    end

    private def locate(now : Time::Span) : String?
      if path = @path
        return path
      end
      if located_at = @located_at
        return nil if now - located_at < LOCATE_INTERVAL
      end
      @located_at = now
      @path = @locator.call
    end

    # 追記分を読む。確認と読み取りの間にログが作り直されていた場合は、読めたぶんだけを返す。
    private def read(path : String, offset : Int64, length : Int32) : Bytes
      buffer = Bytes.new(length)
      filled = 0
      File.open(path, "rb") do |file|
        file.seek(offset)
        while filled < length
          got = file.read(buffer[filled..])
          break if got == 0
          filled += got
        end
      end
      buffer[0, filled]
    end

    # 追記分のうち、改行で終わった行から失敗の行を数える。終わっていない行は次の確認へ持ち越す。
    private def count(chunk : Bytes) : Int32
      text = @carry + String.new(chunk).scrub
      lines = text.split('\n')
      rest = lines.pop
      @carry = rest.bytesize > MAX_CARRY_BYTES ? "" : rest
      lines.count(&.includes?(PATTERN))
    end
  end
end
