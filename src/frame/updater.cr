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
    end

    def initialize(
      @repository : ::Update::Repository,
      @running_version : String,
      @executable_path : String,
      @staged_path : String,
    )
    end

    # 置き換えた版のタグ。置き換えていなければ nil である。
    getter updated_tag : String? = nil

    def run(channel : String) : Result
      check = ::Update::Usecase.new(@repository).check(@running_version, channel)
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
