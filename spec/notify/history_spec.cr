require "../spec_helper"

private def sample_incoming(title = "件名", body = "本文")
  Notify::Incoming.new(
    source: "windows",
    app_id: "com.squirrel.Discord.Discord",
    app_name: "Discord",
    title: title,
    body: body,
  )
end

describe Notify::History do
  it "新しいものから順に返す" do
    history = Notify::History.new
    history.record(sample_incoming("1 件目"), Notify::History::Outcome::Delivered)
    history.record(sample_incoming("2 件目"), Notify::History::Outcome::Dropped)

    history.entries.map(&.title).should eq ["2 件目", "1 件目"]
    history.entries.map(&.outcome).should eq [
      Notify::History::Outcome::Dropped, Notify::History::Outcome::Delivered,
    ]
  end

  it "件数を超えたぶんは古いものから捨てる" do
    history = Notify::History.new(3)
    5.times { |index| history.record(sample_incoming("#{index + 1} 件目"), Notify::History::Outcome::Delivered) }

    history.size.should eq 3
    history.entries.map(&.title).should eq ["5 件目", "4 件目", "3 件目"]
  end

  it "既定では 20 件まで持つ" do
    history = Notify::History.new
    25.times { history.record(sample_incoming, Notify::History::Outcome::Delivered) }

    history.size.should eq 20
  end

  # 表示側は通し番号で同じ項目を選び直す。捨てた項目の番号を使い回すと別の項目を選んでしまう。
  it "通し番号は古いものを捨てても使い回さない" do
    history = Notify::History.new(2)
    3.times { history.record(sample_incoming, Notify::History::Outcome::Delivered) }

    history.entries.map(&.id).should eq [3_i64, 2_i64]
  end

  it "記録と消去のたびに番号が進む" do
    history = Notify::History.new
    before = history.revision
    history.record(sample_incoming, Notify::History::Outcome::Delivered)
    recorded = history.revision
    history.clear

    recorded.should be > before
    history.revision.should be > recorded
    history.empty?.should be_true
  end

  it "空の履歴を消去しても番号は進まない" do
    history = Notify::History.new
    before = history.revision
    history.clear

    history.revision.should eq before
  end

  it "件数に 0 以下は受け付けない" do
    expect_raises(ArgumentError) { Notify::History.new(0) }
  end
end
