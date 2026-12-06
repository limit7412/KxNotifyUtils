require "./models"

module Notify
  # 中継した通知の履歴。直近の数件だけをメモリに持つ。
  #
  # ファイルへは書かない。
  # 通知の本文はログにも残さない約束であり、履歴をファイルへ書くと同じ内容がディスクに残る。
  # そのため履歴は常駐している間だけのもので、終了すると消える。
  #
  # 載せるのは、フィルタを通って通知先へ渡そうとした通知である。
  # フィルタで除外した通知と、一時停止や睡眠で破棄した通知は載せない。
  class History
    # 持っておく件数の既定値。
    # 見逃した通知を確かめ直す用途であり、1 画面に収まる件数にしてある。
    DEFAULT_CAPACITY = 20

    # 通知先へ渡した結果。
    enum Outcome
      # 少なくとも 1 つの通知先が受け取った。
      Delivered
      # どの通知先も受け取らなかった。通知先が未接続のときがこれにあたる。
      Dropped
    end

    struct Entry
      # 記録した順の通し番号。一覧を作り直したあとで同じ項目を見つけるために使う。
      getter id : Int64
      # 中継した時刻（ローカル時刻）。
      getter at : Time
      getter source : String
      getter app_id : String
      getter app_name : String
      # 件名と本文は整形前のものを持つ。
      # 整形後の本文は max_body_length で切り詰められており、見逃した通知を読み直す用途に足りない。
      getter title : String
      getter body : String
      getter outcome : Outcome

      def initialize(
        @id : Int64,
        @at : Time,
        @source : String,
        @app_id : String,
        @app_name : String,
        @title : String,
        @body : String,
        @outcome : Outcome,
      )
      end
    end

    getter capacity : Int32

    # 内容が変わるたびに増える番号。
    # 表示側はこの番号を覚えておき、変わったときだけ一覧を作り直す。
    getter revision : Int64 = 0_i64

    def initialize(@capacity : Int32 = DEFAULT_CAPACITY)
      raise ArgumentError.new("履歴の件数は 1 以上にする") if @capacity < 1
      @entries = Deque(Entry).new(@capacity)
      @next_id = 1_i64
    end

    # 1 件を記録する。件数を超えたぶんは古いものから捨てる。
    def record(incoming : Incoming, outcome : Outcome, at : Time = Time.local) : Entry
      entry = Entry.new(
        id: @next_id,
        at: at,
        source: incoming.source,
        app_id: incoming.app_id,
        app_name: incoming.app_name,
        title: incoming.title,
        body: incoming.body,
        outcome: outcome,
      )
      @next_id += 1
      @entries.shift if @entries.size >= @capacity
      @entries.push(entry)
      @revision += 1
      entry
    end

    # 新しいものから順に並べた写し。
    def entries : Array(Entry)
      @entries.to_a.reverse!
    end

    def size : Int32
      @entries.size
    end

    def empty? : Bool
      @entries.empty?
    end

    def clear : Nil
      return if @entries.empty?
      @entries.clear
      @revision += 1
    end
  end
end
