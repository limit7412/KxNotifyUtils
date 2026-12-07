require "../spec_helper"
require "../../src/frame/update_monitor"

private class MonitorRepository < Update::Repository
  property releases : Array(Update::Release)
  property fetch_error : Exception? = nil

  def initialize(@releases = [] of Update::Release)
  end

  def fetch_releases(channel : String) : Update::Catalog
    if error = @fetch_error
      raise error
    end
    Update::Catalog.new(@releases)
  end

  def download(asset : Update::Asset, path : String) : Nil
  end
end

private def monitor_release(tag : String) : Update::Release
  attached = Update::Asset.new("a" * 64, "https://example.test/#{tag}", 10_i64)
  Update::Release.new(Update::Version.parse?(tag).not_nil!, tag, "https://example.test/#{tag}", false, attached)
end

private def with_store(&)
  path = File.join(Dir.tempdir, "kxnotifyutils-monitor-#{Random::Secure.hex(6)}.json")
  begin
    yield Frame::UpdateStateStore.new(path)
  ensure
    File.delete?(path)
    File.delete?("#{path}.lock")
  end
end

private def build_monitor(
  store : Frame::UpdateStateStore, repository = MonitorRepository.new, version = "1.0.0",
  installed = true, start : -> Bool = -> { true }, cmdline : String? = nil,
  channel : -> String = -> { "stable" },
)
  translate = ->(key : String, vars : Hash(String, String)) { Runtime::I18n.t(key, vars) }
  Frame::UpdateMonitor.new(
    repository, version, store, channel, translate, -> { installed }, start,
    ->(_pid : Int64) { cmdline.as(String?) })
end

describe Frame::UpdateMonitor do
  before_each { Runtime::I18n.locale = "ja" }

  it "確かめる前は、チャンネルと「まだ確認していません」だけを出す" do
    with_store do |store|
      build_monitor(store).lines.should eq ["追っているチャンネル: stable", "最後の確認: まだ確認していません"]
    end
  end

  it "新しい版を見つけたら、その版を出し、確かめた時刻を残す" do
    with_store do |store|
      monitor = build_monitor(store, MonitorRepository.new([monitor_release("1.1.0")]))

      monitor.check_now
      monitor.checking?.should be_false
      monitor.lines.last.should eq "状態: 新しい版 1.1.0 が出ています。「今すぐ更新」で入れられます"
      store.load.last_checked_at.should_not be_nil
    end
  end

  it "チャンネルを変えたら、前のチャンネルで確かめた結果は出さない" do
    with_store do |store|
      channel = "stable"
      monitor = build_monitor(store, MonitorRepository.new([monitor_release("1.1.0")]), channel: -> { channel })
      monitor.check_now
      monitor.lines.size.should eq 3

      channel = "test"
      monitor.lines.should eq ["追っているチャンネル: test", "最後の確認: #{store.load.last_checked_at.not_nil!.to_local.to_s("%Y-%m-%d %H:%M")}"]
      channel = "stable"
      monitor.lines.size.should eq 3
    end
  end

  it "一覧を取れなければ、確認できなかったと出し、確かめた時刻は進めない" do
    with_store do |store|
      repository = MonitorRepository.new
      repository.fetch_error = Exception.new("回線が無い")
      monitor = build_monitor(store, repository)

      monitor.check_now
      monitor.lines.last.should eq "状態: 確認できませんでした。ネットワークを確かめてください"
      store.load.last_checked_at.should be_nil
    end
  end

  it "走っている更新の段階を出し、その間は進行中として扱う" do
    with_store do |store|
      store.change { |state| state.progress = Frame::UpdateState::Progress.new("downloading", 42_i64, Time.utc) }
      monitor = build_monitor(store, cmdline: "/home/deck/.local/bin/kx-notify-utils\0update\0")

      monitor.busy?.should be_true
      monitor.lines.last.should eq "状態: 新しい版を取得しています…"
    end
  end

  it "落ちた更新が残した段階は捨てる" do
    with_store do |store|
      store.change { |state| state.progress = Frame::UpdateState::Progress.new("downloading", 42_i64, Time.utc) }

      # プロセスがいない。
      build_monitor(store).busy?.should be_false
      # 番号が別のプロセスへ使い回されている。
      build_monitor(store, cmdline: "/usr/bin/bash\0-c\0sleep\0").busy?.should be_false
      # 古すぎる。
      store.change { |state| state.progress = Frame::UpdateState::Progress.new("downloading", 42_i64, Time.utc - 1.hour) }
      build_monitor(store, cmdline: "/home/deck/.local/bin/kx-notify-utils\0update\0").busy?.should be_false
    end
  end

  it "最後に走った更新の結末を、時刻と一緒に出す" do
    with_store do |store|
      finished = Time.utc(2026, 12, 7, 3, 0, 0)
      store.change { |state| state.last_run = Frame::UpdateState::LastRun.new("updated", "1.1.0", finished) }

      build_monitor(store).lines.last.should eq "状態: 1.1.0 へ更新しました（#{finished.to_local.to_s("%Y-%m-%d %H:%M")}）"
    end
  end

  it "確認のあとに更新が走っていれば、更新の結末のほうを出す" do
    with_store do |store|
      monitor = build_monitor(store, MonitorRepository.new([monitor_release("1.1.0")]))
      monitor.check_now
      store.change { |state| state.last_run = Frame::UpdateState::LastRun.new("updated", "1.1.0", Time.utc + 1.minute) }

      monitor.lines.last.should start_with "状態: 1.1.0 へ更新しました"
    end
  end

  it "知らない結末や段階が記録にあっても、状態を出さずに済ませる" do
    with_store do |store|
      store.change do |state|
        state.last_run = Frame::UpdateState::LastRun.new("rolled_back", "1.1.0", Time.utc)
        state.progress = Frame::UpdateState::Progress.new("restarting", 42_i64, Time.utc)
      end
      monitor = build_monitor(store, cmdline: "/home/deck/.local/bin/kx-notify-utils\0update\0")

      monitor.busy?.should be_false
      monitor.lines.size.should eq 2
    end
  end

  it "更新を始められたかどうかを、文で返す" do
    with_store do |store|
      build_monitor(store).start.should eq Runtime::I18n.t("dashboard.settings.frame.update_started")
      build_monitor(store, start: -> { false }).start.should eq Runtime::I18n.t("dashboard.settings.frame.update_start_failed")
    end
  end

  it "記録が壊れていても、空として読む" do
    with_store do |store|
      File.write(store.@path, "{ broken")
      build_monitor(store).lines.size.should eq 2
    end
  end
end

describe Frame::UpdateStateStore do
  it "重ねて書き換えても、どちらの変更も残す" do
    with_store do |store|
      other = Frame::UpdateStateStore.new(store.@path)
      store.change { |state| state.last_checked_at = Time.utc }
      other.change { |state| state.last_run = Frame::UpdateState::LastRun.new("updated", "1.1.0", Time.utc) }

      state = store.load
      state.last_checked_at.should_not be_nil
      state.last_run.should_not be_nil
      Dir.glob("#{store.@path}*.tmp").should be_empty
    end
  end
end
