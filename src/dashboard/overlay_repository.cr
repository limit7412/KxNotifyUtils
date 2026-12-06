module Dashboard
  # レーザーで押された位置。画面の左上を原点にした画素で表す。
  record Click, x : Float64, y : Float64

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

    # 前に呼んでから押された位置を、押された順に返す。height は enable_pointer に渡した高さである。
    abstract def clicks(handle : UInt64, height : Int32) : Array(Click)

    # タブが表示されているか。
    abstract def visible?(handle : UInt64) : Bool

    # SteamVR が終了しようとしているか。溜まっているイベントを読み切って答える。
    abstract def quit_requested? : Bool
  end
end
