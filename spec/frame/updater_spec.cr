require "../spec_helper"
require "../../src/frame/updater"

# 決まった候補を返し、取得では決まった中身を書く Repository。
private class StubRepository < Update::Repository
  property releases : Array(Update::Release)
  property content : String = "new binary"
  property download_error : Exception? = nil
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
    if error = @download_error
      raise error
    end
    File.write(path, @content)
  end
end

private def release(tag : String, asset : Bool = true, prerelease : Bool = false) : Update::Release
  attached = asset ? Update::Asset.new("a" * 64, "https://example.test/#{tag}", 10_i64) : nil
  Update::Release.new(Update::Version.parse?(tag).not_nil!, tag, "https://example.test/#{tag}", prerelease, attached)
end

private def with_executable(&)
  directory = File.join(Dir.tempdir, "kxnotifyutils-update-#{Random::Secure.hex(6)}")
  Dir.mkdir_p(directory)
  executable = File.join(directory, "kx-notify-utils")
  File.write(executable, "old binary")
  begin
    yield executable, "#{executable}.new"
  ensure
    FileUtils.rm_rf(directory)
  end
end

describe Frame::Updater do
  # Frame 版は Linux でしか動かない。POSIX の権限とパスの決まりに拠る確認は、Windows の CI では行わない。
  {% unless flag?(:windows) %}
    it "新しい版があれば実行ファイルを置き換え、実行できる権限を付ける" do
      with_executable do |executable, staged|
        updater = Frame::Updater.new(StubRepository.new([release("1.1.0")]), "1.0.0", executable, staged)

        updater.run("stable").should eq Frame::Updater::Result::Updated
        updater.updated_tag.should eq "1.1.0"
        File.read(executable).should eq "new binary"
        File.exists?(staged).should be_false
        (File.info(executable).permissions.value & 0o111).should eq 0o111
      end
    end
  {% end %}

  it "実行中の版が最新なら何もしない" do
    with_executable do |executable, staged|
      updater = Frame::Updater.new(StubRepository.new([release("1.0.0")]), "1.0.0", executable, staged)

      updater.run("stable").should eq Frame::Updater::Result::UpToDate
      File.read(executable).should eq "old binary"
    end
  end

  it "stable ではプレリリースへ置き換えない" do
    with_executable do |executable, staged|
      repository = StubRepository.new([release("1.1.0-test1", prerelease: true)])

      Frame::Updater.new(repository, "1.0.0", executable, staged).run("stable").should eq Frame::Updater::Result::UpToDate
      Frame::Updater.new(repository, "1.0.0", executable, staged).run("test").should eq Frame::Updater::Result::Updated
    end
  end

  it "添付が無い版しか無ければ、最新として扱い置き換えない" do
    with_executable do |executable, staged|
      updater = Frame::Updater.new(StubRepository.new([release("1.1.0", asset: false)]), "1.0.0", executable, staged)

      updater.run("stable").should eq Frame::Updater::Result::UpToDate
      File.read(executable).should eq "old binary"
    end
  end

  it "最新の版に添付が無ければ、添付のある版のうち最も新しいものへ置き換える" do
    with_executable do |executable, staged|
      repository = StubRepository.new([release("1.1.0"), release("1.2.0", asset: false)])
      updater = Frame::Updater.new(repository, "1.0.0", executable, staged)

      updater.run("stable").should eq Frame::Updater::Result::Updated
      updater.updated_tag.should eq "1.1.0"
    end
  end

  it "別のプロセスが更新している間は何もしない" do
    with_executable do |executable, staged|
      lock_path = "#{staged}.lock"
      File.open(lock_path, "a") do |lock|
        lock.flock_exclusive(blocking: false)
        updater = Frame::Updater.new(StubRepository.new([release("1.1.0")]), "1.0.0", executable, staged, lock_path)

        updater.run("stable").should eq Frame::Updater::Result::Busy
        File.read(executable).should eq "old binary"
      end
    end
  end

  it "手元でビルドした版は比べられないので置き換えない" do
    with_executable do |executable, staged|
      updater = Frame::Updater.new(StubRepository.new([release("1.1.0")]), "0.1.0-dev", executable, staged)

      updater.run("stable").should eq Frame::Updater::Result::Unavailable
    end
  end

  it "一覧を取れなければ置き換えない" do
    with_executable do |executable, staged|
      repository = StubRepository.new
      repository.fetch_error = Exception.new("回線が無い")

      Frame::Updater.new(repository, "1.0.0", executable, staged).run("stable").should eq Frame::Updater::Result::Unavailable
    end
  end

  it "取得に失敗したら、元の実行ファイルを残す" do
    with_executable do |executable, staged|
      repository = StubRepository.new([release("1.1.0")])
      repository.download_error = Exception.new("digest が合わない")

      Frame::Updater.new(repository, "1.0.0", executable, staged).run("stable").should eq Frame::Updater::Result::Failed
      File.read(executable).should eq "old binary"
      File.exists?(staged).should be_false
    end
  end

  it "進み具合を消し、結末と確かめた時刻を記録へ残す" do
    with_executable do |executable, staged|
      store = Frame::UpdateStateStore.new("#{executable}.state.json")
      updater = Frame::Updater.new(StubRepository.new([release("1.1.0")]), "1.0.0", executable, staged, state: store)

      updater.run("stable").should eq Frame::Updater::Result::Updated
      state = store.load
      state.progress.should be_nil
      state.last_checked_at.should_not be_nil
      last = state.last_run.not_nil!
      last.outcome.should eq "updated"
      last.tag.should eq "1.1.0"
    end
  end

  it "一覧を取れなかった確認は、確かめた時刻を進めず、結末だけを残す" do
    with_executable do |executable, staged|
      store = Frame::UpdateStateStore.new("#{executable}.state.json")
      repository = StubRepository.new
      repository.fetch_error = Exception.new("回線が無い")

      Frame::Updater.new(repository, "1.0.0", executable, staged, state: store).run("stable")
      state = store.load
      state.last_checked_at.should be_nil
      state.last_run.not_nil!.outcome.should eq "unreachable"
    end
  end

  it "試しに起動できなかった版は入れず、取得したものを捨てる" do
    with_executable do |executable, staged|
      store = Frame::UpdateStateStore.new("#{executable}.state.json")
      asked = [] of {String, String}
      preflight = ->(path : String, tag : String) { asked << {path, tag}; false }
      updater = Frame::Updater.new(
        StubRepository.new([release("1.1.0")]), "1.0.0", executable, staged, state: store, preflight: preflight)

      updater.run("stable").should eq Frame::Updater::Result::Failed
      asked.should eq [{staged, "1.1.0"}]
      File.read(executable).should eq "old binary"
      File.exists?(staged).should be_false
      store.load.last_run.not_nil!.outcome.should eq "verify_failed"
    end
  end

  it "試しの起動が通れば置き換える" do
    with_executable do |executable, staged|
      preflight = ->(_path : String, _tag : String) { true }
      updater = Frame::Updater.new(StubRepository.new([release("1.1.0")]), "1.0.0", executable, staged, preflight: preflight)

      updater.run("stable").should eq Frame::Updater::Result::Updated
    end
  end

  it "別のプロセスが更新している間は、記録に触れない" do
    with_executable do |executable, staged|
      store = Frame::UpdateStateStore.new("#{executable}.state.json")
      lock_path = "#{staged}.lock"
      File.open(lock_path, "a") do |lock|
        lock.flock_exclusive(blocking: false)
        Frame::Updater.new(StubRepository.new([release("1.1.0")]), "1.0.0", executable, staged, lock_path, store).run("stable")
        store.load.last_run.should be_nil
      end
    end
  end
end

describe Frame::Updater::Preflight do
  it "出力が同じ版を表していれば通す。タグの v は無視する" do
    Frame::Updater::Preflight.matches?(true, "1.2.0\n", "1.2.0").should be_true
    Frame::Updater::Preflight.matches?(true, "1.2.0\n", "v1.2.0").should be_true
    Frame::Updater::Preflight.matches?(true, "1.2.0-test3\n", "1.2.0-test3").should be_true
  end

  it "別の版を名乗るか、失敗して終わったものは通さない" do
    Frame::Updater::Preflight.matches?(true, "1.1.0\n", "1.2.0").should be_false
    Frame::Updater::Preflight.matches?(false, "1.2.0\n", "1.2.0").should be_false
    Frame::Updater::Preflight.matches?(true, "", "1.2.0").should be_false
  end

  {% unless flag?(:windows) %}
    it "実行ファイルを version で起動して確かめる" do
      path = File.join(Dir.tempdir, "kxnotifyutils-preflight-#{Random::Secure.hex(6)}")
      File.write(path, "#!/bin/sh\n[ \"$1\" = version ] && echo 1.2.0\n")
      File.chmod(path, 0o755)
      begin
        Frame::Updater::Preflight.verify(path, "1.2.0").should be_true
        Frame::Updater::Preflight.verify(path, "1.3.0").should be_false
        Frame::Updater::Preflight.verify("#{path}.missing", "1.2.0").should be_false
      ensure
        File.delete?(path)
      end
    end
  {% end %}
end
