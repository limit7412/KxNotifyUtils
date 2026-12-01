require "../spec_helper"

private METRIC = SystemHealth::Metric::MEMORY_HARD_FAULTS

# 時刻を spec から進められる取得元と、その時計と読み取り元の組。
private class Harness
  getter reader = Fakes::PageFaultReader.new
  property now : Time::Span = 0.seconds
  getter provider : SystemHealth::PageFaultProvider

  def initialize
    @provider = uninitialized SystemHealth::PageFaultProvider
    @provider = SystemHealth::PageFaultProvider.new(@reader, -> { @now })
  end

  # 時刻と累計を進めて計測値を取る。
  def sample(at : Time::Span, count : UInt32?) : Hash(String, Float64)
    @now = at
    @reader.count = count
    samples = {} of String => Float64
    @provider.sample(samples)
    samples
  end
end

describe SystemHealth::PageFaultProvider do
  it "1 回目の確認では増分が分からず、計測値を書かない" do
    Harness.new.sample(0.seconds, 1000_u32).should be_empty
  end

  it "累計の増分を経過時間で割り、毎秒の回数にする" do
    harness = Harness.new
    harness.sample(0.seconds, 1000_u32)

    harness.sample(2.seconds, 1600_u32)[METRIC].should eq 300.0
  end

  it "直近 10 秒の増分でならし、1 回の確認だけの増減で値が跳ねない" do
    harness = Harness.new
    (0..10).each { |second| harness.sample(second.seconds, (second * 100).to_u32) }

    # 直前の 1 秒は増えていないが、10 秒ぶんでは毎秒 91 回弱になる。
    harness.sample(11.seconds, 1000_u32)[METRIC].should be_close(90.0, 0.01)
    # 増えない状態が 10 秒続けば 0 になる。
    (12..20).each { |second| harness.sample(second.seconds, 1000_u32) }
    harness.sample(21.seconds, 1000_u32)[METRIC].should eq 0.0
  end

  it "確認の間隔が 10 秒より長ければ、前回の確認からの増分で求める" do
    harness = Harness.new
    harness.sample(0.seconds, 0_u32)
    harness.sample(60.seconds, 6000_u32)

    harness.sample(120.seconds, 6600_u32)[METRIC].should eq 10.0
  end

  it "累計が上限を超えて 0 へ戻っても、増分を正しく求める" do
    harness = Harness.new
    harness.sample(0.seconds, UInt32::MAX - 99)

    harness.sample(1.second, 100_u32)[METRIC].should eq 200.0
  end

  it "累計が取れなければ計測値を書かない" do
    harness = Harness.new
    harness.sample(0.seconds, 1000_u32)

    harness.sample(1.second, nil).should be_empty
  end

  it "停止すると、止めていた間の増分を次の回数へ含めない" do
    harness = Harness.new
    harness.sample(0.seconds, 1000_u32)
    harness.provider.stop

    harness.sample(100.seconds, 900_000_u32).should be_empty
    harness.sample(101.seconds, 900_050_u32)[METRIC].should eq 50.0
  end
end

describe "ページングの多発の通知" do
  texts = SystemHealth::Texts.new(
    app_name: "システムヘルス",
    rules: {
      "memory.hard_faults" => SystemHealth::RuleTexts.new(
        title: "ページングが多発", body: "毎秒 {value} 回（使用率 {memory.physical_usage_percent}%）",
        cleared_title: "収まった", cleared_body: ""),
    })

  it "読み込みが毎秒 2000 回以上で、物理メモリの使用率も 90% 以上の状態が 60 秒続いたら warning を出す" do
    provider = Fakes::MetricProvider.new(values: {METRIC => 4500.0, "memory.physical_usage_percent" => 93.0})
    target = SystemHealth::Repository.new(
      [provider.as(SystemHealth::MetricProvider)], SystemHealth::Settings.new, texts)
    target.start

    target.poll_new(0.seconds).should be_empty
    target.poll_new(59.seconds).should be_empty
    fired = target.poll_new(60.seconds)

    fired.map(&.app_id).should eq ["system_health.memory.hard_faults"]
    fired.first.body.should eq "毎秒 4500 回（使用率 93%）"
  end

  it "キャッシュに無いファイルを読む程度の読み込みでは、物理メモリの使用率が高くても知らせない" do
    # 実機では、256 MB のファイルを読むだけで毎秒 700 回に達した。
    provider = Fakes::MetricProvider.new(values: {METRIC => 700.0, "memory.physical_usage_percent" => 94.0})
    target = SystemHealth::Repository.new(
      [provider.as(SystemHealth::MetricProvider)], SystemHealth::Settings.new, texts)
    target.start

    target.poll_new(0.seconds).should be_empty
    target.poll_new(300.seconds).should be_empty
  end

  it "物理メモリに空きがある間は、読み込みが多くても知らせない" do
    provider = Fakes::MetricProvider.new(values: {METRIC => 5000.0, "memory.physical_usage_percent" => 60.0})
    target = SystemHealth::Repository.new(
      [provider.as(SystemHealth::MetricProvider)], SystemHealth::Settings.new, texts)
    target.start

    target.poll_new(0.seconds).should be_empty
    target.poll_new(300.seconds).should be_empty
  end
end
