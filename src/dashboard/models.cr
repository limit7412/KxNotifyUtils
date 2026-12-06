module Dashboard
  # 状態の良し悪し。画面はこの区分から色を決める。
  enum Tone
    # 働いている。
    Ok
    # 働いているが、利用者が知っておくべきことがある。
    Warn
    # 働いていない。
    Ng
    # 良し悪しを付けない（無効にしている、分からない）。
    Muted
    # 良し悪しではなく、種類を見分けるための色。
    Accent
  end

  # 上に並べる札 1 枚。見出し、いまの状態を表す 1 行、その良し悪しを持つ。
  record Card, title : String, value : String, tone : Tone

  # 直近の通知の 1 行。label は通知の出どころ（アプリ名、PC か Frame か）を表す短い文字列である。
  record Row, at : Time, label : String, label_tone : Tone, title : String

  # 設定の 1 項目を、画面でどう操作させるか。
  enum SettingKind
    # 入と切。行のどこを押しても切り替わる。
    Toggle
    # 数値。左右のボタンで減らし、増やす。
    Stepper
    # いくつかの候補から 1 つ。左右のボタンで前後の候補へ移る。
    Choice
    # 項目をまとめる見出し。PC 版の設定ウィンドウの枠にあたる。押せない。
    Heading
  end

  # 設定画面の 1 行。
  #
  # key は項目の名前で、押されたときにそのまま変更の依頼へ載る。
  # value はいまの値を表す文字列で、言語を選んだあとのものである。
  # on は Toggle のときだけ意味を持ち、入なら真にする。
  record Setting, key : String, label : String, kind : SettingKind, value : String, on : Bool = false

  # 設定画面のタブ 1 つ。PC 版の設定ウィンドウのタブにあたる。
  record SettingsTab, key : String, label : String, settings : Array(Setting)

  # 押せる場所。action は押されたときに行うことの名前である。
  record Hit, x : Float64, y : Float64, w : Float64, h : Float64, action : String do
    def contains?(px : Float64, py : Float64) : Bool
      px >= x && px < x + w && py >= y && py < y + h
    end
  end

  # 画面のどのページを出しているか。
  enum Page
    # 状態と直近の通知。
    Status
    # 設定。
    Settings
  end

  # 画面へ出す、ある時点の内容。同じ値なら同じ画面になる。
  #
  # 文字列は言語を選んだあとのもので、画面（view.cr）はここにある文字列をそのまま描く。
  # Frame 版と PC 版は、それぞれの状態からこの形を作る（frame_presenter.cr、pc_presenter.cr）。
  # 画面と、SteamVR へ出す手順（usecase.cr）は両方の版で同じものを使う。
  record Snapshot,
    version : String,
    cards : Array(Card),
    # 直近の通知の見出しの右に出す補足。無ければ空にする。
    note : String,
    rows : Array(Row),
    # 設定画面に並べるタブ。空なら設定のボタンを出さない。
    settings : Array(SettingsTab) = [] of SettingsTab
end
