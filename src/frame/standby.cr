require "json"
require "log"

module Frame
  # ダッシュボードのアイコンの「閉じる」で休んでいる状態（次に SteamVR が起動するまで）。
  #
  # 「閉じる」で常駐のプロセスを終えると、次に Frame を起動するまで戻らない。
  # ユニットはログインのときにしか起動せず、SteamVR だけを起動し直しても起きないためである。
  # そこでプロセスは終えず、タブを消して OpenVR から手を引く。休んでいる間は SteamVR へつなぎに行かない。
  # 休むのはダッシュボードだけで、通知の中継は続ける。中継は SteamVR を使わないためである。
  # 作りは KxFrameControllerManager の Runtime::Standby と同じである。
  #
  # 休みに入ったときの SteamVR を、vrserver のプロセス番号と起動時刻で覚えておく。
  # その vrserver がいなくなるか別のものに替わったら、SteamVR が起動し直したとみて休みを終える。
  #
  # 覚えた内容はファイルに置く。休んでいる間に自動更新が常駐を再起動しても、休みを続けるためである。
  # `start` コマンドはこのファイルを消す。常駐はファイルが消えたのを見て休みを終える。
  # 休んでいる常駐は動いているので、systemd に起動を頼んでも何も起きないからである。
  class Standby
    Log = ::Log.for("standby")

    BINARY = "vrserver"
    # 動いている実行ファイルが消されると、/proc の exe のリンク先にこの印が付く。
    DELETED_SUFFIX = " (deleted)"
    # 休んでいる間に、SteamVR の起動し直しを確かめる間隔。
    CHECK_INTERVAL = 1.second

    @session : String?

    def initialize(@path : String, @proc_directory : String = "/proc")
      @session = load
      @checked_at = nil.as(Time::Instant?)
    end

    def active? : Bool
      !@session.nil?
    end

    # 今の SteamVR を覚えて休みに入る。
    #
    # ファイルへ書けなかったときは、次の確認でファイルが無いのを見て休みを終える。
    def enter : Nil
      session = current_session
      Log.warn { "vrserver のプロセスが見つからない。Frame を起動し直すか start を実行するまで休む" } if session.ends_with?('/')
      @session = session
      @checked_at = nil
      Dir.mkdir_p(File.dirname(@path))
      File.write(@path, {"session" => session}.to_json)
    rescue exception : File::Error
      Log.warn(exception: exception) { "休みの記録を書けなかった: #{@path}" }
    end

    # 休みを続けるかを確かめる。続けるなら真を返す。
    #
    # /proc を読むので、確かめるのは CHECK_INTERVAL ごとにする。
    def check(now : Time::Instant = Time.instant) : Bool
      session = @session || return false
      checked_at = @checked_at
      return true if checked_at && now - checked_at < CHECK_INTERVAL
      @checked_at = now

      if load.nil?
        leave("休みの記録が消されたため、SteamVR へつなぎ直す")
      elsif current_session != session
        leave("SteamVR が起動し直したため、休みを終える")
      else
        return true
      end
      false
    end

    # 休みの記録を消す。`start` コマンドが、休んでいる常駐を起こすために呼ぶ。
    def self.clear(path : String) : Nil
      File.delete?(path)
    end

    private def leave(reason : String) : Nil
      Log.info { reason }
      @session = nil
      File.delete?(@path)
    rescue exception : File::Error
      Log.warn(exception: exception) { "休みの記録を消せなかった: #{@path}" }
    end

    private def load : String?
      JSON.parse(File.read(@path))["session"]?.try(&.as_s?)
    rescue File::Error | JSON::ParseException | TypeCastError
      nil
    end

    # 今の SteamVR を表す文字列。起動のたびに変わる boot_id と、vrserver のプロセス番号と起動時刻を並べる。
    #
    # プロセス番号は使い回されるため、起動時刻を添える。起動時刻は起動からの刻みの数なので、
    # Frame を起動し直した後に同じ値になりうる。boot_id を添えるのはそのためである。
    private def current_session : String
      boot_id = File.read(File.join(@proc_directory, "sys", "kernel", "random", "boot_id")).strip rescue ""
      "#{boot_id}/#{vrservers.sort.join(',')}"
    end

    private def vrservers : Array(String)
      found = [] of String
      Dir.each_child(@proc_directory) do |entry|
        next unless entry.each_char.all?(&.ascii_number?)
        target = File.readlink(File.join(@proc_directory, entry, "exe")) rescue next
        next unless File.basename(target.rchop(DELETED_SUFFIX)) == BINARY
        found << "#{entry}:#{start_time(entry)}"
      end
      found
    rescue File::Error
      [] of String
    end

    # /proc/<pid>/stat の 22 番目の欄（起動時刻）。
    # 2 番目の欄（実行ファイルの名前）は空白や括弧を含みうるため、最後の ) の後ろから数える。
    private def start_time(pid : String) : String
      stat = File.read(File.join(@proc_directory, pid, "stat"))
      stat[(stat.rindex(')') || 0) + 1..].split[19]? || ""
    rescue File::Error
      ""
    end
  end
end
