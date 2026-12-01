require "../spec_helper"

private GB = 1024_u64 ** 3

private def metrics(total_phys, avail_phys, commit_limit, commit_available) : Hash(String, Float64)
  samples = {} of String => Float64
  SystemHealth::MemoryProvider.write(samples, total_phys, avail_phys, commit_limit, commit_available)
  samples
end

describe SystemHealth::MemoryProvider do
  it "物理メモリの使用率と、コミットの上限に対する割合を計測値にする" do
    # 物理メモリ 32 GB、コミットの上限 60 GB の PC で、51 GB をコミットしている状態。
    samples = metrics(32_u64 * GB, 8_u64 * GB, 60_u64 * GB, 9_u64 * GB)

    samples.should eq({
      "memory.physical_usage_percent" => 75.0,
      "memory.commit_usage_percent"   => 85.0,
      "memory.commit_used_gb"         => 51.0,
      "memory.commit_limit_gb"        => 60.0,
    })
  end

  it "コミットの上限が取れなければ、コミットの計測値は書かない" do
    samples = metrics(32_u64 * GB, 8_u64 * GB, 0_u64, 0_u64)

    samples.keys.should eq ["memory.physical_usage_percent"]
  end

  it "物理メモリの合計が取れなければ、使用率は書かない" do
    metrics(0_u64, 0_u64, 60_u64 * GB, 9_u64 * GB).has_key?("memory.physical_usage_percent").should be_false
  end

  it "空きが合計を超えて返っても、使用率は 0 を下回らない" do
    samples = metrics(32_u64 * GB, 33_u64 * GB, 60_u64 * GB, 61_u64 * GB)

    samples["memory.physical_usage_percent"].should eq 0.0
    samples["memory.commit_usage_percent"].should eq 0.0
  end
end

describe "コミットの使用率の通知" do
  it "上限の 90% 以上が 60 秒続いたら warning を出す" do
    provider = Fakes::MetricProvider.new(values: {
      "memory.commit_usage_percent" => 91.4, "memory.commit_used_gb" => 51.2, "memory.commit_limit_gb" => 56.0,
    })
    texts = SystemHealth::Texts.new(
      app_name: "システムヘルス",
      rules: {
        "memory.commit_usage" => SystemHealth::RuleTexts.new(
          title: "コミットが上限に近い", body: "{value}%（{memory.commit_used_gb} GB / {memory.commit_limit_gb} GB）",
          cleared_title: "", cleared_body: ""),
      })
    target = SystemHealth::Repository.new(
      [provider.as(SystemHealth::MetricProvider)], SystemHealth::Settings.new, texts)
    target.start

    target.poll_new(0.seconds).should be_empty
    target.poll_new(59.seconds).should be_empty
    fired = target.poll_new(60.seconds)

    fired.map(&.app_id).should eq ["system_health.memory.commit_usage"]
    fired.first.body.should eq "91%（51 GB / 56 GB）"
    fired.first.icon.should eq Notify::Icon.builtin("warning")
  end
end
