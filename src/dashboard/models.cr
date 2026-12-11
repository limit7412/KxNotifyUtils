require "./overlaykit"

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

  # 設定画面の行（Setting）、タブ（SettingsTab）、下の帯（SettingsBar）の型は、ライブラリのものを使う（overlaykit.cr）。

  # 下の帯のボタンのうち、画面の進め方（usecase.cr）も知っている名前。
  # 保存は版ごとの設定が受け、取り消しは、保存せずに戻るときに画面の進め方が頼む。
  SETTINGS_SAVE    = "action.save"
  SETTINGS_DISCARD = "action.discard"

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
