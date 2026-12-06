require "log"
require "../update/models"
require "../update/repository"
require "../update/usecase"

module Frame
  # Frame 版の更新。
  #
  # 新しい版を GitHub Releases から取り、digest を確かめてから実行ファイルを置き換える。
  # 動いている実行ファイルの上へ直接は書かない。隣へ取ってからリネームで置き換える。
  # 動いているプロセスは古い中身のまま走り、ユニットを起動し直したときに新しい中身へ替わる。
  #
  # 置き換えた版が起動しなかったときに元へ戻す仕組みは持たない。
  # 戻すには、常駐が起動できたかを別のプロセスから確かめる記録が要る。
  # 起動しなくなった場合は、導入のワンライナーを版を指定して実行し直す。
  class Updater
    Log = ::Log.for("update")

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
        replace(channel)
      end
    rescue exception : File::Error
      Log.error(exception: exception) { "更新のロックを取れなかった" }
      Result::Failed
    end

    private def replace(channel : String) : Result
      check = ::Update::Usecase.new(@repository, require_asset: true).check(@running_version, channel)
      return Result::UpToDate if check.outcome.up_to_date?

      release = check.release
      return Result::Unavailable unless check.available? && release

      asset = release.asset
      unless asset
        Log.warn { "#{release.tag} に置き換えに使える添付が無い" }
        return Result::Unavailable
      end

      # digest の照合は download が行う。通らなければ書きかけを消して例外を投げる。
      @repository.download(asset, @staged_path)
      File.chmod(@staged_path, 0o755)
      File.rename(@staged_path, @executable_path)
      @updated_tag = release.tag
      Log.info { "実行ファイルを #{release.tag} へ置き換えた" }
      Result::Updated
    rescue exception
      Log.error(exception: exception) { "更新に失敗した" }
      File.delete?(@staged_path)
      Result::Failed
    end
  end
end
