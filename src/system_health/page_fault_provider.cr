require "./models"
require "./repository"

module SystemHealth
  # ハードページフォールトの累計を読む境界。spec ではテスト用実装に差し替える。
  abstract class PageFaultReader
    # OS の起動からの累計。取れなければ nil を返す。
    # 32 ビットの値であり、上限を超えると 0 へ戻る。
    abstract def read : UInt32?
  end

  # ハードページフォールトの毎秒の回数を取る。
  #
  # OS が持つのは起動からの累計なので、直近の一定時間の増分を経過時間で割って毎秒の回数にする。
  # 1 回の確認ごとの増分をそのまま使うと、値が確認のたびに大きく上下し、
  # 継続時間を条件にした規則が、ページングの続いている間にも数え直しになる。
  class PageFaultProvider < MetricProvider
    PROVIDER_ID = "page_fault"

    # 増分をならす時間の幅。確認の間隔がこれより長ければ、前回の確認からの増分で求める。
    WINDOW = 10.seconds

    record Point, at : Time::Span, count : UInt32

    # clock を受け取るのは、時間の幅を spec から確かめるためである。
    def initialize(@reader : PageFaultReader, @clock : Proc(Time::Span) = -> { Time.monotonic })
      @points = Deque(Point).new
    end

    def provider_id : String
      PROVIDER_ID
    end

    # 止めている間の増分を、次に開始したときの回数へ含めない。
    def stop : Nil
      @points.clear
    end

    def sample(samples : Hash(String, Float64)) : Nil
      count = @reader.read
      return if count.nil?

      now = @clock.call
      @points.push(Point.new(now, count))
      # 時間の幅より古い点は、幅の始まりに最も近い 1 点だけを残す。
      while @points.size > 2 && now - @points[1].at >= WINDOW
        @points.shift
      end

      oldest = @points.first
      elapsed = (now - oldest.at).total_seconds
      # 1 点目では増分が分からない。計測値を書かず、次の確認を待つ。
      return if elapsed <= 0.0

      # 累計が 0 へ戻った場合も、桁あふれを無視した引き算で増分が求まる。
      samples[Metric::MEMORY_HARD_FAULTS] = (count &- oldest.count).to_f64 / elapsed
    end
  end
end
