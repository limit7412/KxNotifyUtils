require "../notify/history"
require "./i18n"

module Runtime
  # 通知履歴の 1 件を、履歴ウィンドウに出す文字列へ直す。
  #
  # ウィンドウから分けてあるのは、libui-ng を読み込まずに spec から呼ぶためである。
  module HistoryRows
    # 一覧の列。数値はテーブルのモデルの列番号として使う。
    #
    # 本文を末尾に置く。本文は長く、手前に置くと後ろの列がウィンドウの外へ押し出される。
    enum Column
      Time    = 0
      Outcome = 1
      App     = 2
      Title   = 3
      Body    = 4
    end

    # 列の見出しの辞書キー。列の並びと同じ順である。
    COLUMN_LABEL_KEYS = {
      Column::Time    => "history.column.time",
      Column::Outcome => "history.column.outcome",
      Column::App     => "history.column.app",
      Column::Title   => "history.column.title",
      Column::Body    => "history.column.body",
    }

    # 一覧のセルに出す長さの上限。全文は下の欄に出すため、一覧は冒頭だけでよい。
    CELL_LIMIT = 120

    def self.cell(entry : Notify::History::Entry, column : Column) : String
      case column
      in .time?    then entry.at.to_s("%m/%d %H:%M")
      in .outcome? then outcome_label(entry.outcome)
      in .app?     then app_label(entry)
      in .title?   then single_line(entry.title)
      in .body?    then single_line(entry.body)
      end
    end

    # 選んだ 1 件の全文。本文は切り詰めず、改行もそのまま出す。
    def self.detail(entry : Notify::History::Entry) : String
      String.build do |io|
        io << I18n.t("history.column.time") << ": " << entry.at.to_s("%Y-%m-%d %H:%M:%S") << '\n'
        io << I18n.t("history.column.app") << ": " << app_label(entry)
        # 表示名があるときは app_id も添える。アプリ別ルールの match_app_id に書く値である。
        io << " (" << entry.app_id << ")" unless entry.app_name.empty? || entry.app_id.empty?
        io << '\n'
        io << I18n.t("history.column.outcome") << ": " << outcome_label(entry.outcome) << '\n'
        io << I18n.t("history.column.title") << ": " << entry.title << '\n'
        io << '\n'
        io << entry.body
      end
    end

    # 表示名が空のソースでは app_id、それも無ければソースの識別子を出す。
    def self.app_label(entry : Notify::History::Entry) : String
      return entry.app_name unless entry.app_name.empty?
      return entry.app_id unless entry.app_id.empty?
      entry.source
    end

    # 網羅の case にしておき、結果を足したときに文言の追加を忘れればコンパイルで止まるようにする。
    def self.outcome_label(outcome : Notify::History::Outcome) : String
      case outcome
      in .delivered? then I18n.t("history.outcome.delivered")
      in .dropped?   then I18n.t("history.outcome.dropped")
      end
    end

    # 改行と連続する空白を 1 つの空白にまとめ、上限で切る。
    # テーブルのセルは 1 行しか出せず、改行を含む文字列を渡すと表示が崩れる。
    def self.single_line(text : String, limit : Int32 = CELL_LIMIT) : String
      line = text.gsub(/\s+/, " ").strip
      return line if line.size <= limit
      "#{line[0, limit]}…"
    end
  end
end
