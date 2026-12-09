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
  #
  # key は通知を見分ける名前で、行を押したときにどの通知かを伝えるのに使う。空の行は押せない。
  # body は通知の本文で、行を押して開く内容のページに出す。一覧には出さない。
  record Row, at : Time, label : String, label_tone : Tone, title : String, key : String = "", body : String = ""

  # 設定画面の 1 行を、どう見せて、どう操作させるか。PC 版の設定ウィンドウの部品に対応する。
  enum SettingKind
    # チェック。行のどこを押しても入と切が替わる。
    Toggle
    # 数値（スピン、スライダー）。左右のボタンで減らし、増やす。値を押すとキーボードで打てる。
    Stepper
    # 選択（コンボ、ラジオ）。左右のボタンで前後の候補へ移る。
    Choice
    # 枠の見出し。押せない。
    Heading
    # 説明や状態を表す文。長ければ折り返す。押せない。
    Note
    # 文字を打つ欄。押すとキーボードが出る。
    Text
    # 「上書きするか」のチェックと、文字を打つ欄の組。アプリ別ルールの上書きの行に使う。
    Optional
    # ボタン。on が偽なら押せない。
    Button
    # 長い文を、枠の中で送って読む欄。枚の残りの高さを使う。PC 版の設定ウィンドウの、読み取り専用の複数行の欄にあたる。
    Document
  end

  # 設定画面の 1 行。
  #
  # key は行の名前で、押されたときにそのまま操作の依頼へ載る。
  # value はいまの値を表す文字列で、言語を選んだあとのものである。
  # on は Toggle と Optional では入かどうか、Button では押せるかどうかを表す。
  # edit は、キーボードを出すときに最初から入れておく文字である。nil の行はキーボードを出さない。
  # multiline は、キーボードで改行を打てるようにするかを表す。
  record Setting, key : String, label : String, kind : SettingKind, value : String = "", on : Bool = false,
    edit : String? = nil, multiline : Bool = false

  # 設定画面の下に出す帯。保存のボタンと、保存の結果や誤りの文を持つ。
  #
  # dirty は、保存していない変更があるかを表す。
  record SettingsBar, message : String = "", dirty : Bool = false, buttons : Array(Setting) = [] of Setting

  # 下の帯のボタンのうち、画面の進め方（usecase.cr）も知っている名前。
  # 保存は版ごとの設定が受け、取り消しは、保存せずに戻るときに画面の進め方が頼む。
  SETTINGS_SAVE    = "action.save"
  SETTINGS_DISCARD = "action.discard"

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
    # 通知 1 件の内容。
    Detail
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
    settings : Array(SettingsTab) = [] of SettingsTab,
    settings_bar : SettingsBar = SettingsBar.new
end
