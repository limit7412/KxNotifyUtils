require "log"
require "../update/models"
require "../update/repository"
require "../update/usecase"
require "./update_state"

module Frame
  # ダッシュボードの設定画面へ見せる、更新の状態と操作。常駐が持つ。
  #
  # 常駐が自分で行うのは「更新を確認」だけである。新しい版があるかを GitHub Releases へ尋ね、結果を覚える。
  # 置き換えは行わない。「今すぐ更新」は別のユニットで `update` を走らせ（Systemd.start_manual_update）、
  # その進み具合と結末は UpdateStateStore から読む。タイマーの自動更新が残した結末も、同じ記録から読める。
  class UpdateMonitor
    Log = ::Log.for("update")

    # 画面へ出す時刻の書式。
    TIME_FORMAT = "%Y-%m-%d %H:%M"

    # 「更新を確認」の結果。確かめたチャンネルも覚える。
    #
    # チャンネルを変えて保存したあとに、前のチャンネルの結果を出さないためである。
    # test で見つけたプレリリースを、stable へ戻したあとも「今すぐ更新で入れられる」と出すと、押しても入らない。
    private record Checked, outcome : String, tag : String?, at : Time, channel : String

    getter? checking : Bool = false

    # channel はいまの設定のチャンネルを返す。start は「今すぐ更新」を始め、始められたら true を返す。
    # cmdline はプロセス番号から /proc/<pid>/cmdline を返す。spec で差し替える。
    def initialize(
      @repository : ::Update::Repository,
      @version : String,
      @store : UpdateStateStore,
      @channel : -> String,
      @translate : Proc(String, Hash(String, String), String),
      @installed : -> Bool,
      @start : -> Bool,
      @cmdline : Proc(Int64, String?) = ->(pid : Int64) { (File.read("/proc/#{pid}/cmdline") rescue nil).as(String?) },
    )
      @checked = nil.as(Checked?)
    end

    # 常駐が systemd のユニットとして入っているか。入っていなければ「今すぐ更新」は使えない。
    def installed? : Bool
      @installed.call
    end

    # 走っている更新の段階。走っていなければ nil である。
    def phase : String?
      @store.load.progress.try do |progress|
        next nil unless UpdateState::PHASES.includes?(progress.phase)
        progress.current?(Time.utc, @cmdline.call(progress.pid)) ? progress.phase : nil
      end
    end

    # 確認か更新が進んでいるか。進んでいる間は、どちらのボタンも押せなくする。
    def busy? : Bool
      checking? || !phase.nil?
    end

    # 新しい版があるかを確かめる。GitHub への問い合わせは数秒かかりうるため、別のファイバで行う。
    def check : Nil
      return if busy?
      @checking = true
      spawn(name: "update_check") { check_now }
    end

    # 確かめて、結果を覚える。
    def check_now : Nil
      @checking = true
      channel = @channel.call
      result = ::Update::Usecase.new(@repository, require_asset: true).check(@version, channel)
      now = Time.utc
      @checked = Checked.new(result.outcome.to_s.underscore, result.release.try(&.tag), now, channel)
      # 確かめられたときだけ時刻を残す。届かなかったものを確認済みとして見せない。
      if result.outcome.up_to_date? || result.outcome.available?
        @store.change { |state| state.last_checked_at = now }
      end
    rescue exception
      Log.error(exception: exception) { "設定画面からの更新の確認に失敗した" }
      @checked = Checked.new("unreachable", nil, Time.utc, channel || @channel.call)
    ensure
      @checking = false
    end

    # 「今すぐ更新」を始める。画面の下の帯へ出す文を返す。
    def start : String
      if @start.call
        Log.info { "設定画面から更新を始めた" }
        t("dashboard.settings.frame.update_started")
      else
        t("dashboard.settings.frame.update_start_failed")
      end
    end

    # 画面へ並べる行。追っているチャンネル、最後に確かめた時刻、いまの状態の順である。
    def lines : Array(String)
      state = @store.load
      checked_at = state.last_checked_at.try(&.to_local.to_s(TIME_FORMAT)) || t("dashboard.settings.frame.update_never")
      lines = [
        t("dashboard.settings.frame.update_channel", {"channel" => @channel.call}),
        t("dashboard.settings.frame.update_last_checked", {"time" => checked_at}),
      ]
      status(state).try { |text| lines << t("dashboard.settings.frame.update_state", {"status" => text}) }
      lines
    end

    # いまの状態を表す文。進んでいるものを先に出し、無ければ新しいほうの結果を出す。
    private def status(state : UpdateState) : String?
      return t("dashboard.settings.frame.update_phase.checking") if checking?
      if running = phase
        return t("dashboard.settings.frame.update_phase.#{running}")
      end

      checked = @checked
      checked = nil if checked && checked.channel != @channel.call
      last = state.last_run
      last = nil if last && !UpdateState::OUTCOMES.includes?(last.outcome)
      # 「更新を確認」のあとに更新が走っていれば、その結末のほうが新しい。
      if checked && (last.nil? || checked.at >= last.finished_at)
        return t("dashboard.settings.frame.update_check.#{checked.outcome}", {"tag" => checked.tag || ""})
      end
      return nil unless last

      text = t("dashboard.settings.frame.update_outcome.#{last.outcome}", {"tag" => last.tag || "", "version" => @version})
      "#{text}（#{last.finished_at.to_local.to_s(TIME_FORMAT)}）"
    end

    private def t(key : String, vars : Hash(String, String) = {} of String => String) : String
      @translate.call(key, vars)
    end
  end
end
