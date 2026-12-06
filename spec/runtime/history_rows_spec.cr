require "../spec_helper"
require "../../src/runtime/history_rows"

private def entry(
  app_name = "Discord",
  app_id = "com.squirrel.Discord.Discord",
  title = "件名",
  body = "本文",
  outcome = Notify::History::Outcome::Delivered,
)
  Notify::History::Entry.new(
    id: 1_i64,
    at: Time.local(2026, 12, 6, 12, 34, 56),
    source: "windows",
    app_id: app_id,
    app_name: app_name,
    title: title,
    body: body,
    outcome: outcome,
  )
end

describe Runtime::HistoryRows do
  after_each { Runtime::I18n.locale = Runtime::I18n::DEFAULT_LOCALE }

  it "列ごとの文字列を返す" do
    row = entry
    Runtime::HistoryRows.cell(row, Runtime::HistoryRows::Column::Time).should eq "12/06 12:34"
    Runtime::HistoryRows.cell(row, Runtime::HistoryRows::Column::App).should eq "Discord"
    Runtime::HistoryRows.cell(row, Runtime::HistoryRows::Column::Title).should eq "件名"
    Runtime::HistoryRows.cell(row, Runtime::HistoryRows::Column::Body).should eq "本文"
    Runtime::HistoryRows.cell(row, Runtime::HistoryRows::Column::Outcome).should eq "送信済み"
  end

  it "どの列にも見出しの辞書キーがある" do
    Runtime::HistoryRows::COLUMN_LABEL_KEYS.keys.should eq Runtime::HistoryRows::Column.values
  end

  # 辞書に無いキーはキー名のまま返る。
  it "どの言語でも見出しと結果を辞書の文言で出す" do
    Runtime::I18n::LOCALES.each_key do |locale|
      Runtime::I18n.locale = locale
      Runtime::HistoryRows::COLUMN_LABEL_KEYS.each_value do |key|
        Runtime::I18n.t(key).should_not eq key
      end
      Notify::History::Outcome.each do |outcome|
        Runtime::HistoryRows.outcome_label(outcome).should_not contain "history."
      end
    end
  end

  it "表示名が無ければ app_id、それも無ければソースの識別子を出す" do
    Runtime::HistoryRows.app_label(entry(app_name: "")).should eq "com.squirrel.Discord.Discord"
    Runtime::HistoryRows.app_label(entry(app_name: "", app_id: "")).should eq "windows"
  end

  it "一覧のセルでは改行と連続する空白を 1 つの空白にまとめる" do
    row = entry(body: "1 行目\r\n2 行目\n\n  3 行目  ")
    Runtime::HistoryRows.cell(row, Runtime::HistoryRows::Column::Body).should eq "1 行目 2 行目 3 行目"
  end

  it "一覧のセルでは長い本文を上限で切る" do
    text = Runtime::HistoryRows.single_line("あ" * 200)
    text.size.should eq Runtime::HistoryRows::CELL_LIMIT + 1
    text.should end_with "…"
  end

  it "全文では本文を切らず、改行も残す" do
    body = "1 行目\n" + "あ" * 200
    detail = Runtime::HistoryRows.detail(entry(body: body, outcome: Notify::History::Outcome::Dropped))

    detail.should end_with body
    detail.should contain "2026-12-06 12:34:56"
    detail.should contain "Discord (com.squirrel.Discord.Discord)"
    detail.should contain "送信できず"
  end

  it "全文では、表示名が無いときに app_id を重ねて出さない" do
    detail = Runtime::HistoryRows.detail(entry(app_name: ""))
    detail.scan("com.squirrel.Discord.Discord").size.should eq 1
  end
end
