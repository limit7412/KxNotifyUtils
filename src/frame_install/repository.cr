module FrameInstall
  # Frame の Devkit のサービス。開発者モードを有効にした Frame が HTTP で待ち受ける。
  abstract class Devkit
    # ssh で入るときのログイン名。サービスに届かなければ nil を返す。
    abstract def login_name(host : String) : String?

    # 公開鍵の登録を頼む。初めての鍵なら Frame が承認の画面を出し、利用者が答えるまで戻らない。
    # 登録されたかを返す。
    abstract def register(host : String, public_key : String) : Bool
  end

  # Frame でコマンドを流す手段。
  abstract class RemoteShell
    # ssh のクライアントが PC にあるか。
    abstract def available? : Bool

    # 公開鍵の 1 行。鍵が無ければ作る。作れなければ nil を返す。
    abstract def public_key : String?

    # コマンドを流し、終了コードを返す。出力は 1 行ずつブロックへ渡す。
    # 接続や認証に失敗したときは CONNECTION_FAILED を返す。
    abstract def run(host : String, user : String, command : String, & : String ->) : Int32

    # ssh が、相手のコマンドではなく自分の失敗（接続、認証）で終わったときの終了コード。
    CONNECTION_FAILED = 255
  end
end
