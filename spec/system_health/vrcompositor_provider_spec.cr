require "../spec_helper"

private METRIC  = SystemHealth::Metric::STEAMVR_GPU_WAIT_FAILURES
private FAILURE = "Tue Nov 24 2026 21:15:03.123 [Error] - Failed to wait for GPU work to complete\n"
private OTHER   = "Tue Nov 24 2026 21:15:04.000 [Info] - Compositor idle\n"

# 一時ディレクトリのログと、時刻を spec から進められる取得元の組。
private class Harness
  getter path : String
  property now : Time::Span = 0.seconds
  getter provider : SystemHealth::VrCompositorLogProvider
  getter locate_count = 0
  # false にすると、ログの場所が見つからなかったことにする。
  property? found = true

  def initialize(directory : String)
    @path = File.join(directory, "vrcompositor.txt")
    @provider = uninitialized SystemHealth::VrCompositorLogProvider
    @provider = SystemHealth::VrCompositorLogProvider.new(
      -> {
        @locate_count += 1
        @found ? @path.as(String?) : nil
      },
      -> { @now })
  end

  def append(text : String) : Nil
    File.open(@path, "a") { |file| file.print(text) }
  end

  def sample(at : Time::Span) : Hash(String, Float64)
    @now = at
    samples = {} of String => Float64
    @provider.sample(samples)
    samples
  end

  def failures(at : Time::Span) : Float64?
    sample(at)[METRIC]?
  end
end

private def with_harness(&)
  directory = File.join(Dir.tempdir, "kx-vrcompositor-#{Random::Secure.hex(8)}")
  Dir.mkdir_p(directory)
  begin
    yield Harness.new(directory)
  ensure
    FileUtils.rm_rf(directory)
  end
end

describe SystemHealth::VrCompositorLogProvider do
  it "開始した時点までに書かれていた失敗は数えない" do
    with_harness do |harness|
      harness.append(FAILURE * 5)

      harness.failures(0.seconds).should eq 0.0
    end
  end

  it "追記された失敗の行だけを数える" do
    with_harness do |harness|
      harness.append(OTHER)
      harness.failures(0.seconds)

      harness.append(FAILURE + OTHER)
      harness.failures(1.second).should eq 1.0
      harness.failures(2.seconds).should eq 1.0
    end
  end

  it "続けて出た失敗の行は、まとめて 1 回と数える" do
    with_harness do |harness|
      harness.append(OTHER)
      harness.failures(0.seconds)

      # 実機のログでは、失敗は数秒のうちに数行から数十行まとまって出ていた。
      harness.append(FAILURE * 8)
      harness.failures(1.second).should eq 1.0
      harness.append(FAILURE * 13)
      harness.failures(6.seconds).should eq 1.0
    end
  end

  it "前の失敗の行から 60 秒空いたら、別の 1 回として数える" do
    with_harness do |harness|
      harness.append(OTHER)
      harness.failures(0.seconds)
      harness.append(FAILURE)
      harness.failures(10.seconds).should eq 1.0

      harness.append(FAILURE)
      harness.failures(69.seconds).should eq 1.0
      # 間隔は直前の行から測る。かたまりの始まりからではない。
      harness.append(FAILURE)
      harness.failures(128.seconds).should eq 1.0
      harness.append(FAILURE)
      harness.failures(188.seconds).should eq 2.0
    end
  end

  it "回数を数えている時間の幅も計測値にする" do
    with_harness do |harness|
      harness.append(OTHER)

      harness.sample(0.seconds)["steamvr.gpu_wait_window_min"].should eq 60.0
    end
  end

  it "60 分より前に読んだ失敗は数えから外す" do
    with_harness do |harness|
      harness.append(OTHER)
      harness.failures(0.seconds)
      harness.append(FAILURE)
      harness.failures(10.minutes).should eq 1.0
      harness.append(FAILURE)
      harness.failures(40.minutes).should eq 2.0

      harness.failures(69.minutes + 59.seconds).should eq 2.0
      harness.failures(70.minutes).should eq 1.0
      harness.failures(100.minutes).should eq 0.0
    end
  end

  it "書きかけの行は、改行が来てから数える" do
    with_harness do |harness|
      harness.append(OTHER)
      harness.failures(0.seconds)

      harness.append("Tue Nov 24 2026 21:15:03.123 [Error] - Failed to wait ")
      harness.failures(1.second).should eq 0.0
      harness.append("for GPU work to complete\n")
      harness.failures(2.seconds).should eq 1.0
    end
  end

  it "ログが作り直されて短くなったら、新しいログを先頭から読む" do
    with_harness do |harness|
      harness.append(OTHER * 10)
      harness.failures(0.seconds)
      harness.append(FAILURE)
      harness.failures(1.second).should eq 1.0

      File.write(harness.path, FAILURE)
      harness.failures(2.minutes).should eq 2.0
    end
  end

  it "作り直されたログが前の読み取り位置より長くても、先頭から読む" do
    with_harness do |harness|
      harness.append(OTHER)
      harness.failures(0.seconds)

      # SteamVR は前のログを別の名前へ移し、同じ名前で新しいログを作る。
      File.rename(harness.path, harness.path + ".previous")
      # 失敗の行は、前の読み取り位置より手前にだけ置く。
      File.write(harness.path, FAILURE + OTHER * 5)
      harness.failures(1.second).should eq 1.0
    end
  end

  it "ログが無い間は計測値を書かず、後からできたログは先頭から読む" do
    with_harness do |harness|
      harness.sample(0.seconds).should be_empty

      harness.append(FAILURE)
      harness.failures(1.second).should eq 1.0
    end
  end

  it "ログの場所が見つからなければ計測値を書かず、60 秒おきに探し直す" do
    with_harness do |harness|
      harness.found = false

      harness.sample(0.seconds).should be_empty
      harness.sample(59.seconds).should be_empty
      harness.locate_count.should eq 1

      harness.found = true
      harness.append(FAILURE)
      harness.failures(60.seconds).should eq 1.0
      harness.locate_count.should eq 2
    end
  end

  it "停止すると回数を捨て、次に開始した時点の末尾から読む" do
    with_harness do |harness|
      harness.append(OTHER)
      harness.failures(0.seconds)
      harness.append(FAILURE)
      harness.failures(1.second).should eq 1.0

      harness.provider.stop
      harness.append(FAILURE)

      harness.failures(2.seconds).should eq 0.0
    end
  end

  it "文字として読めないバイトが混ざっていても、失敗の行を数える" do
    with_harness do |harness|
      harness.append(OTHER)
      harness.failures(0.seconds)

      File.open(harness.path, "a") do |file|
        file.write(Bytes[0xff, 0xfe, 0x0a])
        file.print(FAILURE)
      end
      harness.failures(1.second).should eq 1.0
    end
  end

  describe ".locate" do
    it "openvrpaths.vrpath の log 配列からログの場所を見つける" do
      with_harness do |harness|
        root = File.dirname(harness.path)
        logs = File.join(root, "steam-logs")
        Dir.mkdir_p(File.join(root, "openvr"))
        Dir.mkdir_p(logs)
        File.write(File.join(root, "openvr", "openvrpaths.vrpath"), {"log" => [logs]}.to_json)
        File.write(File.join(logs, "vrcompositor.txt"), OTHER)

        SystemHealth::VrCompositorLogProvider.locate(root, nil).should eq File.join(logs, "vrcompositor.txt")
      end
    end

    it "設定ファイルから見つからなければ、Steam の既定のインストール先を試す" do
      with_harness do |harness|
        root = File.dirname(harness.path)
        logs = File.join(root, "Steam", "logs")
        Dir.mkdir_p(File.join(root, "openvr"))
        Dir.mkdir_p(logs)
        File.write(File.join(root, "openvr", "openvrpaths.vrpath"), "{}")
        File.write(File.join(logs, "vrcompositor.txt"), OTHER)

        SystemHealth::VrCompositorLogProvider.locate(root, root).should eq File.join(logs, "vrcompositor.txt")
      end
    end

    it "ログがどこにも無ければ nil を返す" do
      with_harness do |harness|
        root = File.dirname(harness.path)

        SystemHealth::VrCompositorLogProvider.locate(root, root).should be_nil
        SystemHealth::VrCompositorLogProvider.locate(nil, nil).should be_nil
      end
    end
  end
end

describe "SteamVR の GPU 待ち失敗の通知" do
  it "直近 60 分の失敗が 4 回に達した周期に warning を出し、減れば解除する" do
    with_harness do |harness|
      texts = SystemHealth::Texts.new(
        app_name: "システムヘルス",
        rules: {
          "steamvr.gpu_wait_failures" => SystemHealth::RuleTexts.new(
            title: "GPU 待ちの失敗", body: "直近 {steamvr.gpu_wait_window_min} 分で {value} 回",
            cleared_title: "収まった", cleared_body: "{value} 回"),
        })
      settings = SystemHealth::Settings.from_section(
        JSON.parse(%({"alerts": {"steamvr.gpu_wait_failures": {"notify_clear": true}}})))
      target = SystemHealth::Repository.new(
        [harness.provider.as(SystemHealth::MetricProvider)], settings, texts)
      target.start
      harness.append(OTHER)
      poll = ->(at : Time::Span) do
        harness.now = at
        target.poll_new(at)
      end
      poll.call(0.seconds).should be_empty

      # 異常終了した日のログにならい、まとまった失敗を間を空けて書く。
      harness.append(FAILURE * 4)
      poll.call(15.minutes).should be_empty
      harness.append(FAILURE * 6)
      poll.call(30.minutes).should be_empty
      harness.append(FAILURE)
      poll.call(45.minutes).should be_empty
      harness.append(FAILURE * 2)
      fired = poll.call(55.minutes)

      fired.map(&.app_id).should eq ["system_health.steamvr.gpu_wait_failures"]
      fired.first.body.should eq "直近 60 分で 4 回"
      fired.first.icon.should eq Notify::Icon.builtin("warning")

      # 失敗が止まると、60 分より前のものから数えを外れる。2 回まで減ったところで解除になる。
      poll.call(75.minutes).should be_empty
      poll.call(90.minutes).map(&.body).should eq ["2 回"]

      # SteamVR を閉じたときに出る数十行は 1 回であり、それだけでは発報しない。
      harness.append(FAILURE * 39)
      poll.call(200.minutes).should be_empty
    end
  end
end
