require "crypto/subtle"
require "json"
require "random/secure"

# Steam Frame の中継。
#
# Frame の XSOverlay は WebSocket を 127.0.0.1 でしか待ち受けない。
# Frame 版の KxNotifyUtils が LAN から WebSocket を受け、通知だけを XSOverlay へ渡す。
# メッセージの形は XSOverlay の WebSocket API と同じにしてあり、
# PC 版は XSOverlay へ送るのと同じエンベロープを中継へ送る。
module FrameRelay
  # 中継が待ち受ける既定のポート。
  #
  # XSOverlay の使うポート（UDP の 42069、WebSocket の 42070、UI の 42071）から離してある。
  DEFAULT_PORT = 24207

  # 前の版の既定のポート。Frame の XSOverlay が UI のために 127.0.0.1 で待ち受けていて、中継では取れない。
  LEGACY_PORT = 42071

  # 設定に書かれたポートを、使うポートへ直す。前の版の既定は、いまの既定へ読み替える。
  def self.migrate_port(port : Int32) : Int32
    port == LEGACY_PORT ? DEFAULT_PORT : port
  end

  # mDNS で名乗るサービスの種別と、インスタンスの名前。
  SERVICE  = "_kxnotifyutils._tcp.local"
  INSTANCE = "KxNotifyUtils.#{SERVICE}"

  # 中継のやり取りの版。形を変えたら上げる。
  PROTOCOL = 1

  # XSOverlay へ渡すコマンド。
  #
  # XSOverlay の API はオーバーレイや設定の操作も受け付ける。
  # 中継が全部を通すと、XSOverlay が 127.0.0.1 に閉じている API を LAN へ開け直すことになる。
  NOTIFICATION_COMMAND = "SendNotification"
  ALLOWED_COMMANDS     = [NOTIFICATION_COMMAND, "RequestPlatformInformation"]

  # 受け付けるメッセージ 1 つの上限。base64 のアイコンを載せた通知が収まる大きさにしてある。
  MAX_MESSAGE_BYTES = 1024 * 1024

  # 件名へ足す印の長さの上限。件名そのものが視界に収まらなくなる長さは受け付けない。
  MAX_TITLE_PREFIX = 32

  # 接続の直後に中継が送る挨拶のコマンド。XSOverlay のコマンドとは重ならない名前にする。
  HELLO_COMMAND = "RelayHello"

  # 共有トークン。同じ LAN の他の機器から通知を送られないよう、接続のクエリで確かめる。
  module Token
    # URL のクエリへそのまま書ける文字だけを通す。
    PATTERN = /\A[A-Za-z0-9_\-]{16,128}\z/

    def self.generate : String
      Random::Secure.hex(16)
    end

    def self.valid?(token : String) : Bool
      token.matches?(PATTERN)
    end

    # 一致を、先頭から何文字合っているかで所要時間が変わらない比べ方で確かめる。
    # 空のトークンは、設定されていないものとして常に不一致にする。
    def self.match?(expected : String, given : String?) : Bool
      return false if expected.empty? || given.nil?
      Crypto::Subtle.constant_time_compare(expected, given)
    end
  end

  # 受け取ったメッセージを XSOverlay へ渡してよいかの判断。
  module Filter
    # エンベロープのうち、判断に使う項目だけを読む。
    private struct Head
      include JSON::Serializable

      getter command : String
      getter target : String = ""
    end

    def self.allowed?(text : String) : Bool
      return false if text.bytesize > MAX_MESSAGE_BYTES
      head = Head.from_json(text)
      ALLOWED_COMMANDS.includes?(head.command)
    rescue JSON::Error
      false
    end

    # 通知のメッセージなら、その件名を返す。Frame 版のダッシュボードが直近の通知として出す。
    # 件名は jsonData（JSON を文字列にしたもの）の中にある。
    def self.notification_title(text : String) : String?
      notification(text).try(&.first)
    end

    # 通知のメッセージなら、その件名と本文を返す。本文が無ければ空にする。
    # Frame 版のダッシュボードが、直近の通知とその内容として出す。
    def self.notification(text : String) : {String, String}?
      envelope = JSON.parse(text)
      return nil unless envelope["command"]?.try(&.as_s?) == NOTIFICATION_COMMAND

      data = envelope["jsonData"]?.try(&.as_s?)
      return nil unless data

      fields = JSON.parse(data)
      title = fields["title"]?.try(&.as_s?)
      return nil unless title

      {title, fields["content"]?.try(&.as_s?) || ""}
    rescue JSON::Error | TypeCastError
      nil
    end

    # 通知のメッセージなら、件名の頭へ印を足したものを返す。
    #
    # Frame 版は自分でも通知を出すので、同じ画面に PC から来た通知と Frame の通知が並ぶ。
    # 印はそれを見分けるためのものである。件名のほかの項目は、受け取ったまま渡す。
    # 通知でないものと、読めないものは、そのまま返す。
    def self.with_title_prefix(text : String, prefix : String) : String
      return text if prefix.empty?

      envelope = JSON.parse(text).as_h
      return text unless envelope["command"]?.try(&.as_s?) == NOTIFICATION_COMMAND

      data = JSON.parse(envelope["jsonData"].as_s).as_h
      data["title"] = JSON::Any.new(prefix + (data["title"]?.try(&.as_s?) || ""))
      envelope["jsonData"] = JSON::Any.new(data.to_json)
      envelope.to_json
    rescue JSON::Error | TypeCastError | KeyError
      text
    end
  end

  # 接続の直後に中継が送る挨拶。
  #
  # PC 版はこれで Frame 版の版を知り、食い違いを利用者へ伝える。
  # 更新は Frame 版の自動更新に任せるため、PC 版は伝えるだけにする。
  struct Hello
    include JSON::Serializable

    getter version : String
    getter protocol : Int32

    def initialize(@version : String, @protocol : Int32 = PROTOCOL)
    end

    # XSOverlay のエンベロープと同じ形に包む。
    def to_envelope : String
      {
        "sender"   => "KxNotifyUtils",
        "target"   => "",
        "command"  => HELLO_COMMAND,
        "jsonData" => to_json,
        "rawData"  => nil,
      }.to_json
    end

    private struct Envelope
      include JSON::Serializable

      getter command : String

      @[JSON::Field(key: "jsonData")]
      getter json_data : String = ""
    end

    # 挨拶でなければ nil を返す。XSOverlay からの応答もこの接続で届くためである。
    def self.parse?(text : String) : Hello?
      envelope = Envelope.from_json(text)
      return nil unless envelope.command == HELLO_COMMAND
      Hello.from_json(envelope.json_data)
    rescue JSON::Error
      nil
    end
  end
end
