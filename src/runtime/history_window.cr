require "log"
require "uing"
require "./i18n"
require "./history_rows"
require "../notify/history"

module Runtime
  # 通知履歴のウィンドウ。
  #
  # 直近に中継した通知を新しい順の一覧で出し、選んだ 1 件の全文を下の欄に出す。
  # 履歴そのものは notify が持ち、ここは読んで表示するだけである。
  #
  # 設定ウィンドウのタブにはしていない。
  # 設定ウィンドウは未保存の下書きと保存のボタンを持つ編集の画面であり、
  # 見るだけの履歴を置くと、閉じるときの未保存の警告が履歴を見ただけの利用者にも出る。
  class HistoryWindow
    Log = ::Log.for("runtime")

    # 表示中に履歴の変化を見に行く間隔。
    # 見るのは番号 1 つであり、変わっていなければ何もしない。
    REFRESH_INTERVAL = 500.milliseconds

    def initialize(@history : Notify::History)
      @window = nil.as(UIng::Window?)
      # 表示しているか。閉じても隠すだけで破棄しないため、ウィンドウの有無とは別に持つ。
      @visible = false
      # 一覧に出している内容。テーブルのモデルはここから読む。
      @entries = [] of Notify::History::Entry
      @table = nil.as(UIng::Table?)
      # ハンドラとモデルはインスタンス変数が生かし続ける。
      # テーブルより先に回収されると、描画のたびの呼び出しが宙を指す。
      @handler = nil.as(UIng::Table::Model::Handler?)
      @model = nil.as(UIng::Table::Model?)
      # テーブルへ知らせてある行数。作り直すときに、削除を何行ぶん伝えるかに使う。
      @rows_notified = 0
      @detail = nil.as(UIng::MultilineEntry?)
      @clear_button = nil.as(UIng::Button?)
      # 選んでいる項目の通し番号。新しい通知で行がずれても同じ項目を選び直すために持つ。
      @selected_id = nil.as(Int64?)
      # 一覧の作り直しと選択の戻しで on_selection_changed が動くのを抑える。
      @suppress_selection = false
      # 一覧へ映してある履歴の番号。
      @shown_revision = -1_i64
      @next_refresh = Time.monotonic
    end

    # トレイメニューから開く。既に作ってあれば、今の履歴を映して表示し直す。
    def open : Nil
      window = @window ||= build_window
      reload
      window.show
      @visible = true
    end

    def open? : Bool
      @visible
    end

    # 主ループから呼ぶ。表示している間だけ、履歴が変わっていれば一覧を作り直す。
    def tick(now : Time::Span = Time.monotonic) : Nil
      return unless @visible
      return if now < @next_refresh

      @next_refresh = now + REFRESH_INTERVAL
      reload if @history.revision != @shown_revision
    end

    private def build_window : UIng::Window
      window = UIng::Window.new(I18n.t("history.window_title"), 720, 520, false)
      window.margined = true

      root = UIng::Box.new(:vertical, padded: true)
      root.append(
        UIng::Label.new(I18n.t("history.note", {"count" => @history.capacity.to_s})), false)
      root.append(build_table, true)

      detail = UIng::MultilineEntry.new
      detail.read_only = true
      @detail = detail
      root.append(detail, true)
      root.append(build_footer(window), false)

      window.child = root
      window.on_closing do
        close(window)
        false
      end
      window
    end

    private def build_table : UIng::Table
      handler = UIng::Table::Model::Handler.new
      handler.num_columns { HistoryRows::Column.values.size }
      handler.column_type { |_column| UIng::Table::Value::Type::String }
      handler.num_rows { @entries.size }
      handler.cell_value { |row, column| UIng::Table::Value.new(cell(row, column)) }
      @handler = handler

      model = UIng::Table::Model.new(handler)
      @model = model

      table = UIng::Table.new(model)
      @table = table
      table.selection_mode = UIng::Table::Selection::Mode::ZeroOrOne
      HistoryRows::COLUMN_LABEL_KEYS.each do |column, key|
        table.append_text_column(I18n.t(key), column.value, -1)
      end

      table.on_selection_changed do |selection|
        next if @suppress_selection

        row = selection.num_rows > 0 ? selection.rows.first : -1
        @selected_id = @entries[row]?.try(&.id) if row >= 0
        @selected_id = nil if row < 0
        show_detail
      end
      table
    end

    private def build_footer(window : UIng::Window) : UIng::Box
      footer = UIng::Box.new(:horizontal, padded: true)

      clear = UIng::Button.new(I18n.t("history.clear"))
      clear.on_clicked do
        @history.clear
        reload
      end
      @clear_button = clear
      footer.append(clear, false)

      footer.append(UIng::Label.new(""), true)

      close = UIng::Button.new(I18n.t("settings.footer.close"))
      close.on_clicked { close(window) }
      footer.append(close, false)
      footer
    end

    # 破棄せず隠す。設定ウィンドウと同じ扱いである。
    private def close(window : UIng::Window) : Nil
      window.hide
      @visible = false
    end

    # 一覧のセルの文字列。
    #
    # 行の範囲は自分で確かめる。削除を伝えてから描き直すまでの間に
    # 消えた行を聞かれることがあり、そのときは空で答える。
    private def cell(row : Int32, column : Int32) : String
      entry = @entries[row]?
      kind = HistoryRows::Column.from_value?(column)
      return "" unless entry && kind

      HistoryRows.cell(entry, kind)
    end

    # 一覧を今の履歴に合わせ、選択を戻す。
    #
    # テーブルは行の増減を通知で受け取る。行数が変わらなければ全行の変更として、
    # 変わっていれば旧の行数ぶんの削除と新の行数ぶんの挿入として伝える。
    private def reload : Nil
      @shown_revision = @history.revision
      @entries = @history.entries
      model = @model
      return unless model

      @suppress_selection = true
      if @rows_notified == @entries.size
        @entries.size.times { |index| model.row_changed(index) }
      else
        (@rows_notified - 1).downto(0) { |index| model.row_deleted(index) }
        @entries.size.times { |index| model.row_inserted(index) }
        @rows_notified = @entries.size
      end
      apply_selection
      @suppress_selection = false

      show_detail
      @clear_button.try { |button| @entries.empty? ? button.disable : button.enable }
    end

    # 選んでいた項目が残っていれば選び直す。件数から押し出されていれば選択を消す。
    private def apply_selection : Nil
      table = @table
      return unless table

      row = @selected_id.try { |id| @entries.index { |entry| entry.id == id } }
      @selected_id = nil unless row
      table.selection = UIng::Table::Selection.new(row ? [row] : [] of Int32)
    end

    # 下の欄に、選んでいる 1 件の全文か、選んでいないときの案内を出す。
    #
    # 同じ内容なら書き直さない。書き直すと読んでいる途中のスクロール位置が先頭へ戻る。
    private def show_detail : Nil
      detail = @detail
      return unless detail

      entry = @selected_id.try { |id| @entries.find { |candidate| candidate.id == id } }
      text = if entry
               HistoryRows.detail(entry)
             elsif @entries.empty?
               I18n.t("history.empty")
             else
               I18n.t("history.select_hint")
             end
      detail.text = text unless detail.text == text
    end
  end
end
