require "json"
require "log"

module Frame
  # 更新が残す記録。ダッシュボードの設定画面が読み、進み具合と結末として見せる。
  #
  # 更新は常駐とは別のプロセス（タイマーの `update --auto`、手で打った `update`、画面の「今すぐ更新」）が行う。
  # 常駐はそのプロセスの中を見られないため、メモリではなくファイルに置く。
  # 見せるための記録であり、更新するかどうかの判断には使わない。
  class UpdateState
    include JSON::Serializable

    # 最後に GitHub Releases を確かめられた時刻。届かなかった確認では進めない。
    property last_checked_at : Time? = nil
    # 走っている更新の段階。終われば nil に戻す。
    property progress : Progress? = nil
    # 最後に走った更新の結末。
    property last_run : LastRun? = nil

    def initialize
    end

    # 段階の名前。画面の文言は `dashboard.settings.frame.update_phase.<名前>` から引く。
    PHASE_CHECKING    = "checking"
    PHASE_DOWNLOADING = "downloading"
    PHASE_VERIFYING   = "verifying"

    # 結末の名前。画面の文言は `dashboard.settings.frame.update_outcome.<名前>` から引く。
    OUTCOME_UPDATED       = "updated"
    OUTCOME_UP_TO_DATE    = "up_to_date"
    OUTCOME_UNREACHABLE   = "unreachable"
    OUTCOME_INCOMPLETE    = "incomplete"
    OUTCOME_UNKNOWN       = "unknown"
    OUTCOME_NO_ASSET      = "no_asset"
    OUTCOME_VERIFY_FAILED = "verify_failed"
    OUTCOME_FAILED        = "failed"

    OUTCOMES = [
      OUTCOME_UPDATED, OUTCOME_UP_TO_DATE, OUTCOME_UNREACHABLE, OUTCOME_INCOMPLETE,
      OUTCOME_UNKNOWN, OUTCOME_NO_ASSET, OUTCOME_VERIFY_FAILED, OUTCOME_FAILED,
    ]
    PHASES = [PHASE_CHECKING, PHASE_DOWNLOADING, PHASE_VERIFYING]

    # 走っている更新の段階と、走らせているプロセス。
    #
    # 更新のプロセスが途中で落ちると、ファイルには段階が残ったままになる。
    # 読む側はプロセス番号を見て、もう走っていない更新の段階を捨てる。
    struct Progress
      include JSON::Serializable

      getter phase : String
      getter pid : Int64
      getter started_at : Time

      # 更新はユニットの TimeoutStartSec（15 分）で止められる。それより古い段階は、落ちた更新の残りである。
      MAX_AGE = 30.minutes

      def initialize(@phase, @pid, @started_at)
      end

      # この段階を、走っている更新のものとして信じてよいか。
      #
      # cmdline は pid のプロセスの /proc/<pid>/cmdline（NUL 区切り）で、プロセスがいなければ nil を渡す。
      # プロセスがいるだけでは足りない。落ちた更新の番号が、別のプロセスへ使い回されることがある。
      # そのため、update として動いていることまで見る。
      def current?(now : Time, cmdline : String?) : Bool
        return false if now - @started_at > MAX_AGE
        return false unless cmdline
        arguments = cmdline.split('\0', remove_empty: true)
        !arguments.empty? && arguments[1]? == "update"
      end
    end

    # 走り終えた更新の結末。
    struct LastRun
      include JSON::Serializable

      getter outcome : String
      getter tag : String?
      getter finished_at : Time

      def initialize(@outcome, @tag, @finished_at)
      end
    end
  end

  # 更新の記録をファイルへ置く。
  class UpdateStateStore
    Log = ::Log.for("update")

    def initialize(@path : String)
    end

    # 読めなければ空の記録として扱う。壊れた記録のせいで更新や画面が止まるよりよい。
    def load : UpdateState
      return UpdateState.new unless File.exists?(@path)
      UpdateState.from_json(File.read(@path))
    rescue exception : JSON::Error | IO::Error
      Log.warn { "更新の記録を読めないため空として扱う: #{@path}（#{exception.message}）" }
      UpdateState.new
    end

    # 書きかけを読ませないよう、隣へ書いてからリネームする。
    #
    # 一時ファイルの名前はプロセスごとに分ける。常駐と更新のプロセスが同じ名前へ書くと、
    # 片方がリネームしたあとにもう片方が書き続け、置いたはずの記録が書きかけになる。
    def save(state : UpdateState) : Nil
      Dir.mkdir_p(File.dirname(@path))
      temporary = "#{@path}.#{Process.pid}.tmp"
      File.write(temporary, state.to_json)
      File.rename(temporary, @path)
    end

    # 読んで書き換える。書けなくても投げない。記録は見せるためのものであり、更新を止める理由にはならない。
    #
    # 読んでから書くまでを、ロックのファイルで 1 つの書き手に絞る。
    # 常駐（「更新を確認」）と更新のプロセスが重なると、先に読んだ側が、もう片方の書いた段階や結末を古い中身で上書きする。
    # 更新どうしの排他（update.lock）とは別のロックである。そちらは更新の間ずっと持たれるので、常駐が待てない。
    # ロックは OS がプロセスの終了で外す。
    def change(&) : Nil
      Dir.mkdir_p(File.dirname(@path))
      File.open("#{@path}.lock", "a") do |lock|
        lock.flock_exclusive
        state = load
        yield state
        save(state)
      end
    rescue exception : IO::Error
      Log.warn { "更新の記録を書けなかった: #{@path}（#{exception.message}）" }
    end
  end
end
