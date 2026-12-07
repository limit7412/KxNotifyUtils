require "log"
require "../update/models"
require "../update/repository"
require "../update/usecase"
require "./update_state"

module Frame
  # Frame 版の更新。
  #
  # 新しい版を GitHub Releases から取り、digest を確かめてから実行ファイルを置き換える。
  # 動いている実行ファイルの上へ直接は書かない。隣へ取ってからリネームで置き換える。
  # 動いているプロセスは古い中身のまま走り、ユニットを起動し直したときに新しい中身へ替わる。
  #
  # 取得したものは、置き換える前に試しに起動して確かめる（Preflight）。
  # digest が確かめるのは、取ったものがリリースの添付と同じかどうかまでである。
  # 添付そのものがこのヘッドセットで起動できるかは、起動してみないと分からない。
  #
  # 置き換えた版が常駐として起動しなかったときに元へ戻す仕組みは持たない。
  # 戻すには、常駐が起動できたかを別のプロセスから確かめる記録が要る。
  # 起動しなくなった場合は、導入のワンライナーを版を指定して実行し直す。
  #
  # 進み具合と結末は UpdateStateStore へ残す。ダッシュボードの設定画面がそれを読む。
  class Updater
    Log = ::Log.for("update")

    # 取得した実行ファイルを `version` で起動し、tag の版を名乗るかを見る。
    module Preflight
      # `version` は設定も SteamVR も読まずに版を出して終わる。これより長く掛かるなら起動に問題がある。
      TIMEOUT = 10.seconds

      def self.verify(path : String, tag : String) : Bool
        output = IO::Memory.new
        process = Process.new(path, ["version"], output: output, error: Process::Redirect::Close)
        done = Channel(Process::Status).new(1)
        spawn(name: "update_preflight") { done.send(process.wait) }

        status = select
        when received = done.receive
          received
        when timeout(TIMEOUT)
          process.terminate(graceful: false)
          Log.warn { "試しに起動した #{path} が #{TIMEOUT.total_seconds.to_i} 秒で終わらなかった" }
          return false
        end

        matches?(status.success?, output.to_s, tag).tap do |ok|
          Log.warn { "試しに起動した #{path} が #{tag} を名乗らなかった（終了コード #{status.exit_code}）: #{output.to_s.strip}" } unless ok
        end
      rescue exception : IO::Error | File::Error
        Log.warn { "取得した実行ファイルを試しに起動できなかった: #{path}（#{exception.message}）" }
        false
      end

      # 出力が tag と同じ版を表しているか。
      # 手動の安定版のタグは v が付くことがあり、実行ファイルが名乗る版には付かない。版として比べる。
      def self.matches?(success : Bool, output : String, tag : String) : Bool
        return false unless success

        printed = ::Update::Version.parse?(output.strip)
        expected = ::Update::Version.parse?(tag)
        return printed == expected if printed && expected

        output.strip == tag
      end
    end

    enum Result
      # 新しい版へ置き換えた。
      Updated
      # 実行中の版が最新である。
      UpToDate
      # 確かめられなかった、または置き換えに使える添付が無かった。
      Unavailable
      # 取得か置き換えに失敗した。
      Failed
      # 別のプロセスが更新している。
      Busy
    end

    def initialize(
      @repository : ::Update::Repository,
      @running_version : String,
      @executable_path : String,
      @staged_path : String,
      lock_path : String? = nil,
      @state : UpdateStateStore? = nil,
      @preflight : Proc(String, String, Bool)? = nil,
    )
      @lock_path = lock_path || "#{@staged_path}.lock"
    end

    # 置き換えた版のタグ。置き換えていなければ nil である。
    getter updated_tag : String? = nil

    # 更新は 1 度に 1 つのプロセスだけが行う。
    #
    # タイマーの自動更新と、利用者が実行した update が重なることがある。
    # 取得先のファイルは 1 つなので、重なると片方が書いている途中のファイルをもう片方が切り詰める。
    # digest は受け取ったデータに対して確かめるため、この壊れ方は見つけられない。
    # ロックは OS がプロセスの終了で外す。途中で落ちても次の更新を妨げない。
    def run(channel : String) : Result
      Dir.mkdir_p(File.dirname(@lock_path))
      File.open(@lock_path, "a") do |lock|
        begin
          lock.flock_exclusive(blocking: false)
        rescue IO::Error
          Log.info { "別のプロセスが更新しているため、何もしない" }
          return Result::Busy
        end
        outcome = UpdateState::OUTCOME_FAILED
        begin
          result, outcome = replace(channel)
          result
        ensure
          finish(outcome)
        end
      end
    rescue exception : File::Error
      Log.error(exception: exception) { "更新のロックを取れなかった" }
      Result::Failed
    end

    # 結末と、記録へ残す結末の名前を返す。
    private def replace(channel : String) : {Result, String}
      progress(UpdateState::PHASE_CHECKING)
      check = ::Update::Usecase.new(@repository, require_asset: true).check(@running_version, channel)
      # 確かめられたときだけ時刻を残す。届かなかったものを確認済みとして見せない。
      checked if check.outcome.up_to_date? || check.outcome.available?
      return {Result::UpToDate, UpdateState::OUTCOME_UP_TO_DATE} if check.outcome.up_to_date?

      release = check.release
      return {Result::Unavailable, check.outcome.to_s.underscore} unless check.available? && release

      asset = release.asset
      unless asset
        Log.warn { "#{release.tag} に置き換えに使える添付が無い" }
        return {Result::Unavailable, UpdateState::OUTCOME_NO_ASSET}
      end

      @target_tag = release.tag
      progress(UpdateState::PHASE_DOWNLOADING)
      # digest の照合は download が行う。通らなければ書きかけを消して例外を投げる。
      @repository.download(asset, @staged_path)
      File.chmod(@staged_path, 0o755)

      if preflight = @preflight
        progress(UpdateState::PHASE_VERIFYING)
        unless preflight.call(@staged_path, release.tag)
          File.delete?(@staged_path)
          return {Result::Failed, UpdateState::OUTCOME_VERIFY_FAILED}
        end
      end

      File.rename(@staged_path, @executable_path)
      @updated_tag = release.tag
      Log.info { "実行ファイルを #{release.tag} へ置き換えた" }
      {Result::Updated, UpdateState::OUTCOME_UPDATED}
    rescue exception
      Log.error(exception: exception) { "更新に失敗した" }
      File.delete?(@staged_path)
      {Result::Failed, UpdateState::OUTCOME_FAILED}
    end

    # 入れようとした版のタグ。結末の記録に使う。
    @target_tag : String? = nil

    private def progress(phase : String) : Nil
      @state.try &.change do |state|
        state.progress = UpdateState::Progress.new(phase, Process.pid.to_i64, Time.utc)
      end
    end

    private def checked : Nil
      @state.try &.change { |state| state.last_checked_at = Time.utc }
    end

    # 段階を消し、結末を残す。
    private def finish(outcome : String) : Nil
      @state.try &.change do |state|
        state.progress = nil
        state.last_run = UpdateState::LastRun.new(outcome, @target_tag, Time.utc)
      end
    end
  end
end
