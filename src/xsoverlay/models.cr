require "json"
require "../notify/models"

# シンク実装：XSOverlay。
# 中立形式の Message を XSOverlay の通知オブジェクトへ変換する（仕様書 4.4 節）。
module XSOverlay
  SINK_ID = "xsoverlay"

  # 送信経路。UDP はレガシー API への退避手段であり、ドキュメント上は非推奨とする。
  enum Transport
    Websocket
    Udp
  end

  # 送り先。XSOverlay が PC で動く構成と、Steam Frame の中で動く構成がある。
  enum Destination
    # PC の XSOverlay に届くならそこへ送り、届かず HMD が Steam Frame のときだけ Frame へ送る。
    Auto
    # PC の XSOverlay へ送る。
    Pc
    # Steam Frame の XSOverlay へ送る。
    Frame
  end

  # XSOverlay の通知オブジェクト。
  struct NotificationObject
    include JSON::Serializable

    # 1 は通常の通知。2 のメディアプレイヤー連携は本ツールの対象外とする。
    getter type : Int32 = 1
    getter title : String
    getter content : String
    getter timeout : Float64
    getter height : Float64
    getter opacity : Float64
    getter volume : Float64

    @[JSON::Field(key: "audioPath")]
    getter audio_path : String

    @[JSON::Field(key: "useBase64Icon")]
    getter use_base64_icon : Bool

    getter icon : String

    @[JSON::Field(key: "sourceApp")]
    getter source_app : String

    def initialize(
      @title : String,
      @content : String,
      @timeout : Float64,
      @height : Float64,
      @opacity : Float64,
      @volume : Float64,
      @audio_path : String,
      @use_base64_icon : Bool,
      @icon : String,
      @source_app : String,
      @type : Int32 = 1,
    )
    end

    # 中立形式からの変換。
    # コアはそのまま対応づけ、表示ヒントの height と opacity は XSOverlay が解釈できるため反映する。
    def self.from_message(message : Notify::Message) : NotificationObject
      icon = message.icon
      new(
        title: message.title,
        content: message.body,
        timeout: message.timeout,
        height: message.hints.height,
        opacity: message.hints.opacity,
        volume: message.volume,
        audio_path: message.sound,
        use_base64_icon: icon.try(&.base64?) || false,
        icon: icon.try(&.value) || "default",
        source_app: message.source_app,
      )
    end

    # base64 のアイコンを既定のアイコンへ差し替えた写し。
    # Frame の中継が受ける大きさを超える通知から、アイコンだけを落とすために使う。
    def without_base64_icon : NotificationObject
      return self unless @use_base64_icon

      NotificationObject.new(
        title: @title,
        content: @content,
        timeout: @timeout,
        height: @height,
        opacity: @opacity,
        volume: @volume,
        audio_path: @audio_path,
        use_base64_icon: false,
        icon: LegacyNotificationObject::FALLBACK_ICON,
        source_app: @source_app,
        type: @type,
      )
    end
  end

  # レガシーの UDP API へ送る通知オブジェクト。
  #
  # WebSocket の通知オブジェクトと項目は同じだが、種別のキーだけが messageType になる。
  # XSOverlay は messageType が 1 でない UDP の通知を無視するため、
  # NotificationObject をそのまま送ると表示されない。
  struct LegacyNotificationObject
    include JSON::Serializable

    # 1 つの UDP データグラムに載せられる本体の上限（65535 - IP ヘッダ 20 - UDP ヘッダ 8）。
    # これを超えると送信そのものが失敗する。
    MAX_DATAGRAM_BYTES = 65_507

    # 分割されずに LAN を通る大きさ（イーサネットの MTU 1500 - IP ヘッダ 20 - UDP ヘッダ 8）。
    #
    # 別のマシンへ送るときはこれを上限にする。
    # 超えたデータグラムは IP の層で分割され、断片が 1 つ欠けるだけで通知ごと失われる。
    # 欠けたことは送る側から分からない。
    UNFRAGMENTED_BYTES = 1472

    # 上限を超えたときに base64 のアイコンと差し替える組み込みアイコン。
    FALLBACK_ICON = "default"

    @[JSON::Field(key: "messageType")]
    getter message_type : Int32 = 1

    getter title : String
    getter content : String
    getter timeout : Float64
    getter height : Float64
    getter opacity : Float64
    getter volume : Float64

    @[JSON::Field(key: "audioPath")]
    getter audio_path : String

    @[JSON::Field(key: "useBase64Icon")]
    getter use_base64_icon : Bool

    getter icon : String

    @[JSON::Field(key: "sourceApp")]
    getter source_app : String

    def initialize(
      @title : String,
      @content : String,
      @timeout : Float64,
      @height : Float64,
      @opacity : Float64,
      @volume : Float64,
      @audio_path : String,
      @use_base64_icon : Bool,
      @icon : String,
      @source_app : String,
    )
    end

    def self.from_message(message : Notify::Message) : LegacyNotificationObject
      object = NotificationObject.from_message(message)
      new(
        title: object.title,
        content: object.content,
        timeout: object.timeout,
        height: object.height,
        opacity: object.opacity,
        volume: object.volume,
        audio_path: object.audio_path,
        use_base64_icon: object.use_base64_icon,
        icon: object.icon,
        source_app: object.source_app,
      )
    end

    # base64 のアイコンを組み込みアイコンへ差し替えた複製。
    def without_base64_icon : LegacyNotificationObject
      return self unless @use_base64_icon
      LegacyNotificationObject.new(
        title: @title,
        content: @content,
        timeout: @timeout,
        height: @height,
        opacity: @opacity,
        volume: @volume,
        audio_path: @audio_path,
        use_base64_icon: false,
        icon: FALLBACK_ICON,
        source_app: @source_app,
      )
    end

    # 送信する JSON。max_bytes を超えるときは base64 のアイコンを落とす。
    #
    # 落とすのはアイコンだけで、件名と本文は削らない。
    # アイコンを落としても超える通知は、そのままの大きさで返す。
    # 本文は max_body_length で先に切り詰めてあり、ここで二重に削る理由が無い。
    def to_datagram(max_bytes : Int32) : String
      json = to_json
      return json if json.bytesize <= max_bytes
      without_base64_icon.to_json
    end
  end

  # WebSocket API のエンベロープ。
  struct Envelope
    include JSON::Serializable

    getter sender : String
    getter target : String
    getter command : String

    @[JSON::Field(key: "jsonData")]
    getter json_data : String

    @[JSON::Field(key: "rawData")]
    getter raw_data : String?

    def initialize(
      @json_data : String,
      @sender : String = "KxNotifyUtils",
      @target : String = "xsoverlay",
      @command : String = "SendNotification",
      @raw_data : String? = nil,
    )
    end

    def self.for(notification : NotificationObject) : Envelope
      new(json_data: notification.to_json)
    end
  end

  # sinks.xsoverlay セクション（仕様書 5 章）。
  class Settings
    include JSON::Serializable

    property enabled : Bool = true
    property transport : Transport = Transport::Websocket
    property websocket_port : Int32 = 42070
    property udp_port : Int32 = 42069

    # 送り先の選び方。既定の auto は、Frame を使わない利用者の挙動を変えない。
    property destination : Destination = Destination::Auto

    # PC の XSOverlay のホスト。XSOverlay を別のマシンで動かすときに書き換える。
    property host : String = DEFAULT_HOST

    # Steam Frame のホスト。Frame のホスト名を変えたときや、名前を引けないときに書き換える。
    property frame_host : String = DEFAULT_FRAME_HOST

    # Frame 版の中継の既定のポートと、前の版の既定のポート（FrameRelay と同じ）。
    # このファイルは中継を知らないため、同じ値であることは spec で確かめる。
    DEFAULT_FRAME_RELAY_PORT = 24207
    LEGACY_FRAME_RELAY_PORT  = 42071

    # Steam Frame の中継のポート。mDNS で見つからなかったときに使う。
    property frame_relay_port : Int32 = DEFAULT_FRAME_RELAY_PORT

    # 前の版の既定のポート（42071）は、いまの既定へ読み替える。
    #
    # 42071 は Frame の XSOverlay が使っていて、Frame 版の中継はそこで待ち受けられない。
    # 前の版が書き出した設定ファイルに残っている値を、そのまま使わないようにする。
    def after_initialize
      @frame_relay_port = DEFAULT_FRAME_RELAY_PORT if @frame_relay_port == LEGACY_FRAME_RELAY_PORT
    end

    # Steam Frame の中継の共有トークン。空なら中継を使わず、Frame へは UDP で送る。
    property frame_token : String = ""

    PORT_RANGE = 1..65535

    # 共有トークンとして受け付ける文字（FrameRelay::Token と同じ）。
    # このファイルは中継を知らないため、同じ並びであることは spec で確かめる。
    TOKEN_PATTERN = /\A[A-Za-z0-9_\-]{16,128}\z/

    DEFAULT_HOST = "localhost"

    # Steam Frame が mDNS で名乗る既定の名前。
    # IP アドレスは DHCP の割り当てで変わるため、既定値には名前を使う。
    DEFAULT_FRAME_HOST = "frame.local"

    # ホストとして受け付ける文字。ホスト名、IPv4、IPv6 のリテラルを書ける。
    #
    # 値は WebSocket の URL へ埋め込む。
    # 空白や / や ? を通すと、パスやクエリを書き足して接続先を変えられてしまう。
    HOST_PATTERN = /\A[A-Za-z0-9._:\-]+\z/

    def initialize
    end

    def self.from_section(section : JSON::Any?) : Settings
      return Settings.new if section.nil?
      Settings.from_json(section.to_json)
    end

    def self.validate(section : JSON::Any?) : Array(String)
      settings = begin
        from_section(section)
      rescue ex : JSON::Error
        return ["sinks.xsoverlay の書式が不正である: #{ex.message}"]
      end

      errors = [] of String
      unless PORT_RANGE.includes?(settings.websocket_port)
        errors << "sinks.xsoverlay.websocket_port はポート番号の範囲で指定する"
      end
      unless PORT_RANGE.includes?(settings.udp_port)
        errors << "sinks.xsoverlay.udp_port はポート番号の範囲で指定する"
      end
      unless settings.host.matches?(HOST_PATTERN)
        errors << "sinks.xsoverlay.host はホスト名か IP アドレスで指定する"
      end
      unless settings.frame_host.matches?(HOST_PATTERN)
        errors << "sinks.xsoverlay.frame_host はホスト名か IP アドレスで指定する"
      end
      unless PORT_RANGE.includes?(settings.frame_relay_port)
        errors << "sinks.xsoverlay.frame_relay_port はポート番号の範囲で指定する"
      end
      unless settings.frame_token.empty? || settings.frame_token.matches?(TOKEN_PATTERN)
        errors << "sinks.xsoverlay.frame_token は Frame 版が表示したトークンをそのまま指定する"
      end
      errors
    end

    # host だけを差し替えた複製。Frame 宛てのシンクを同じ型の設定で作るために使う。
    def with_host(host : String) : Settings
      copy = Settings.from_json(to_json)
      copy.host = host
      copy
    end
  end
end
