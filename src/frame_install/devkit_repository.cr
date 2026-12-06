require "http/client"
require "log"
require "./models"
require "./repository"

module FrameInstall
  # Devkit のサービスを HTTP で呼ぶ実装。
  #
  # 決まりは SteamOS Devkit Client と、それと互換の sdev（neguse/sdev）の実装に合わせた。
  # ログイン名は GET /login-name の本文で返る。
  # 登録は POST /register へ「公開鍵の 1 行、空白、決まった文字列、改行」を送り、200 が返れば通っている。
  class HttpDevkit < Devkit
    Log = ::Log.for("frame_install")

    CONNECT_TIMEOUT = 5.seconds
    READ_TIMEOUT    = 5.seconds
    # 登録の要求は、利用者がヘッドセットで承認するまで返らない。
    APPROVAL_TIMEOUT = 90.seconds

    def initialize(@port : Int32 = DEVKIT_PORT)
    end

    def login_name(host : String) : String?
      response = client(host, READ_TIMEOUT, &.get("/login-name"))
      return nil unless response.status.ok?

      response.body.strip.presence
    rescue exception : IO::Error | Socket::Error | IO::TimeoutError
      Log.info { "Devkit のサービスに届かない（#{host}:#{@port}）: #{exception.message}" }
      nil
    end

    def register(host : String, public_key : String) : Bool
      headers = HTTP::Headers{"Content-Type" => "text/plain"}
      body = "#{public_key.strip} #{MAGIC_PHRASE}\n"
      response = client(host, APPROVAL_TIMEOUT, &.post("/register", headers: headers, body: body))
      Log.info { "鍵の登録の応答: #{response.status_code}" }
      response.status.ok?
    rescue exception : IO::Error | Socket::Error | IO::TimeoutError
      Log.warn { "鍵の登録を頼めなかった（#{host}:#{@port}）: #{exception.message}" }
      false
    end

    private def client(host : String, read_timeout : Time::Span, & : HTTP::Client -> HTTP::Client::Response) : HTTP::Client::Response
      client = HTTP::Client.new(host, @port)
      client.connect_timeout = CONNECT_TIMEOUT
      client.read_timeout = read_timeout
      begin
        yield client
      ensure
        client.close
      end
    end
  end
end
