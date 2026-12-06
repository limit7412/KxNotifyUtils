require "json"
require "../frame_relay/models"
require "../update/models"

module Frame
  # 中継の設定。
  class RelaySection
    include JSON::Serializable

    property enabled : Bool = true
    property port : Int32 = FrameRelay::DEFAULT_PORT
    # 共有トークン。install が生成して書く。空の間は、どこからの接続も受けない。
    property token : String = ""
    # mDNS で中継を名乗るか。
    property advertise : Bool = true

    def initialize
    end
  end

  # Frame の中の XSOverlay への接続の設定。
  class XSOverlaySection
    include JSON::Serializable

    property websocket_port : Int32 = 42070

    def initialize
    end
  end

  # 更新の設定。
  class UpdateSection
    include JSON::Serializable

    # タイマーから起きたときに、新しい版へ置き換えるか。
    property auto_update : Bool = true
    # 追うチャンネル。"stable" は安定版だけ、"test" はプレリリースも見る。
    property channel : String = "stable"

    def initialize
    end
  end

  # Frame 版の設定ファイル全体。
  #
  # Windows 版の設定とは別の形にしてある。
  # Frame 版が持つのは中継に要る項目だけで、Windows 版の通知元やトレイの項目は意味を持たない。
  # Frame 本体のバッテリーの残量の通知。
  class BatterySection
    include JSON::Serializable

    PERCENT_RANGE = 1..99

    property enabled : Bool = true
    # この残量以下になったら知らせる。
    property low_percent : Int32 = 20
    # この残量以下になったら、もう一度強く知らせる。
    property critical_percent : Int32 = 10

    def initialize
    end
  end

  # 外部サービスの障害検知。PC 版が中継につないでいる間は PC 版に任せる。
  class ServiceStatusSection
    include JSON::Serializable

    property enabled : Bool = true

    def initialize
    end
  end

  # SteamVR のダッシュボードに出すタブ。
  class DashboardSection
    include JSON::Serializable

    property enabled : Bool = true
    # libopenvr_api.so の場所。空なら既定の場所を探す。
    property openvr_library_path : String = ""

    def initialize
    end
  end

  class Config
    include JSON::Serializable

    PORT_RANGE = 1..65535

    property relay : RelaySection = RelaySection.new
    property xsoverlay : XSOverlaySection = XSOverlaySection.new
    property update : UpdateSection = UpdateSection.new
    property battery : BatterySection = BatterySection.new
    property service_status : ServiceStatusSection = ServiceStatusSection.new
    property dashboard : DashboardSection = DashboardSection.new
    property log_level : String = "info"

    def initialize
    end

    # 誤りの一覧。空なら使える設定である。
    def validate : Array(String)
      errors = [] of String
      errors << "relay.port はポート番号の範囲で指定する" unless PORT_RANGE.includes?(@relay.port)
      unless @relay.token.empty? || FrameRelay::Token.valid?(@relay.token)
        errors << "relay.token は英数字と - と _ の 16 文字以上で指定する"
      end
      unless PORT_RANGE.includes?(@xsoverlay.websocket_port)
        errors << "xsoverlay.websocket_port はポート番号の範囲で指定する"
      end
      unless BatterySection::PERCENT_RANGE.includes?(@battery.low_percent) &&
             BatterySection::PERCENT_RANGE.includes?(@battery.critical_percent)
        errors << "battery.low_percent と battery.critical_percent は 1 から 99 で指定する"
      end
      unless @battery.critical_percent < @battery.low_percent
        errors << "battery.critical_percent は battery.low_percent より小さくする"
      end
      unless ::Update::CHANNELS.includes?(@update.channel)
        errors << "update.channel は #{::Update::CHANNELS.join(" / ")} のいずれかで指定する"
      end
      errors
    end

    # ファイルを読む。無ければ既定値を返す。
    #
    # 読めない、または誤りのある設定では例外を投げる。
    # 既定値で動かすと、利用者が閉じたつもりの中継が開いたり、トークンが空のまま動いたりする。
    def self.load(path : String) : Config
      return Config.new unless File.exists?(path)

      config = Config.from_json(File.read(path))
      errors = config.validate
      raise InvalidError.new(errors) unless errors.empty?
      config
    rescue ex : JSON::Error
      raise InvalidError.new(["設定ファイルを読めない: #{ex.message}"])
    end

    # 書き出す。トークンを含むため、持ち主だけが読める権限にする。
    def save(path : String) : Nil
      Dir.mkdir_p(File.dirname(path))
      temporary = "#{path}.tmp"
      File.write(temporary, to_pretty_json + "\n", perm: 0o600)
      File.rename(temporary, path)
    end

    class InvalidError < Exception
      getter errors : Array(String)

      def initialize(@errors : Array(String))
        super(@errors.join("\n"))
      end
    end
  end
end
