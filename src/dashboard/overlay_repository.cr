module Dashboard
  # レーザーで押された位置。画面の左上を原点にした画素で表す。
  record Click, x : Float64, y : Float64

  # レーザーの動きの種類。
  enum PointerKind
    # トリガーを引いた。
    Press
    # レーザーの当たる位置が動いた。トリガーを引いていなくても届く。
    Move
    # トリガーを離した。
    Release
    # レーザーがタブの外へ出た。位置は持たない。
    Leave
  end

  # レーザーの動き 1 つ。位置は、画面の左上を原点にした画素で表す。
  record PointerEvent, kind : PointerKind, x : Float64 = 0.0, y : Float64 = 0.0

  # 前に読んでから起きた、タブへの入力。
  #
  # typed は、キーボードの完了が押されたときに打ってあった文字である。押されていなければ nil。
  # keyboard_closed は、キーボードが閉じたことを表す。完了を押さずに閉じたときも真になる。
  # closed は、ダッシュボードのアイコンに出る「閉じる」が押されたことを表す。
  # scroll は、スティックやタッチパッドで送った量を、ホイールの刻みの数で表す。正は上（前）へ送る向きである。
  # motions は、レーザーの動きを起きた順に並べたものである。clicks の位置も Release として入る。
  record Input, clicks : Array(Click), typed : String? = nil, keyboard_closed : Bool = false, closed : Bool = false,
    scroll : Float64 = 0.0, motions : Array(PointerEvent)? = nil do
    # レーザーの動きを、起きた順に返す。画面の進め方（usecase.cr）はこれを読む。
    # motions を渡されていなければ、clicks を離した動きとして並べる。
    def pointer : Array(PointerEvent)
      motions || clicks.map { |click| PointerEvent.new(PointerKind::Release, click.x, click.y) }
    end
  end

  # ダッシュボードのタブを SteamVR へ出す手段。
  #
  # 画面の進め方（usecase.cr）はこの抽象だけを使う。spec では呼び出しを記録する実装へ差し替える。
  abstract class OverlayRepository
    # SteamVR へつなぐ。SteamVR が動いていなければ false を返す。繰り返し呼んでよい。
    abstract def open : Bool
    abstract def opened? : Bool
    abstract def close : Nil

    # ダッシュボードのタブを作り、そのハンドルを返す。
    abstract def create_dashboard(key : String, name : String, width_m : Float32) : UInt64?
    abstract def destroy(handle : UInt64) : Nil

    # 画素（上の行から順の RGBA）を渡す。
    abstract def set_raw(handle : UInt64, pixels : Bytes, width : Int32, height : Int32) : Bool

    # 直前に作ったタブのアイコン（上の行から順の RGBA）を渡す。SteamVR はタブの一覧にこれを並べる。
    abstract def set_thumbnail(pixels : Bytes, width : Int32, height : Int32) : Bool

    # レーザーで押せるようにする。押された位置は、幅 width、高さ height の画素の座標で届くようになる。
    abstract def enable_pointer(handle : UInt64, width : Int32, height : Int32) : Bool

    # ダッシュボードのアイコンに「閉じる」のボタンを出す。押されたことは input の closed で受け取る。
    # 出さない版（PC 版）は実装しない。
    def enable_close(handle : UInt64) : Bool
      false
    end

    # 前に呼んでからの入力を返す。height は enable_pointer に渡した高さである。
    abstract def input(handle : UInt64, height : Int32) : Input

    # SteamVR のキーボードを出す。description は何を打つ欄かの説明、text は最初から入れておく文字である。
    # 出せなければ false を返す。打った結果は input の typed で受け取る。
    abstract def show_keyboard(handle : UInt64, description : String, text : String, multiline : Bool) : Bool

    # タブが表示されているか。
    abstract def visible?(handle : UInt64) : Bool

    # SteamVR が終了しようとしているか。溜まっているイベントを読み切って答える。
    abstract def quit_requested? : Bool
  end
end
