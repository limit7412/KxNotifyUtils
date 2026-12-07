require "json"
require "../config/models"
require "../config/repository"
require "../config/usecase"
require "../desktop_notification/models"
require "../frame_relay/models"
require "../service_status/models"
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
    # PC 版から来た通知の件名の頭へ足す印。Frame 版が自分で出す通知と見分けるためのもの。空なら足さない。
    property title_prefix : String = "PC: "

    def initialize
    end

    # 前の版の既定のポート（42071）は、いまの既定へ読み替える。
    #
    # 前の版の install は、既定値を設定ファイルへ書き出している。
    # 読み替えないと、版を上げても XSOverlay と重なるポートを使い続ける。
    def after_initialize
      @port = FrameRelay.migrate_port(@port)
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

  # 睡眠時の停止。Windows 版の sleep セクションから、OyasumiVR 連携を除いた形である。
  # OyasumiVR は PC で動くアプリで、Frame の中には相手がいない。
  class SleepSection
    include JSON::Serializable

    # ダッシュボードから始めたおやすみモードを続ける時間。スケジュールが有効なら使わず、次の終了時刻までとする。
    property manual_duration_h : Int32 = 8
    property schedule : ::Config::SleepSchedule = ::Config::SleepSchedule.new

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

  # Frame 版の設定ファイル全体。
  #
  # Windows 版の設定ファイルとは別の形だが、通知の扱いを決める項目は同じ名前と同じ型で持つ。
  # filter、defaults、rules は Windows 版の型をそのまま使い、sleep は OyasumiVR を除いた形、
  # service_status は Windows 版の sources.service_status と同じ形である。
  # 通知元と通知先を識別子で引く入れ物（sources、sinks）にはしていない。
  # Frame 版の通知先は自分の中の XSOverlay に決まっており、通知元も版に固定の 3 つである。
  class Config
    include JSON::Serializable

    PORT_RANGE = 1..65535

    property relay : RelaySection = RelaySection.new
    property xsoverlay : XSOverlaySection = XSOverlaySection.new
    property update : UpdateSection = UpdateSection.new
    property battery : BatterySection = BatterySection.new
    # デスクトップの通知（D-Bus）。
    property desktop : DesktopNotification::Settings = DesktopNotification::Settings.new
    # 外部サービスの障害検知。PC 版が中継につないでいる間は PC 版に任せる。
    property service_status : ServiceStatus::Settings = ServiceStatus::Settings.new
    property filter : ::Config::Filter = ::Config::Filter.new
    property defaults : ::Config::Defaults = ::Config::Defaults.new
    property rules : Array(::Config::Rule) = [] of ::Config::Rule
    property sleep : SleepSection = SleepSection.new
    property dashboard : DashboardSection = DashboardSection.new
    property log_level : String = "info"
    # 表示の言語。"auto" は環境変数（LANG など）に従う。反映は次に起動したときである。
    property language : String = "auto"

    def initialize
    end

    # 誤りの一覧。空なら使える設定である。
    def validate : Array(String)
      errors = [] of String
      errors << "relay.port はポート番号の範囲で指定する" unless PORT_RANGE.includes?(@relay.port)
      unless @relay.token.empty? || FrameRelay::Token.valid?(@relay.token)
        errors << "relay.token は英数字と - と _ の 16 文字以上で指定する"
      end
      if @relay.title_prefix.size > FrameRelay::MAX_TITLE_PREFIX
        errors << "relay.title_prefix は #{FrameRelay::MAX_TITLE_PREFIX} 文字以内で指定する"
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
      errors.concat(ServiceStatus::Settings.validate(JSON.parse(@service_status.to_json)))
      # 通知の扱いを決める項目は、Windows 版と同じ検証を通す。
      validator = ::Config::Usecase.new(::Config::FileRepository.new(""))
      validator.register_validator("sinks.xsoverlay") { |_section| [] of String }
      validator.validate(to_root).each { |error| errors << error.to_s }
      errors
    end

    # 通知の扱いを決める項目を、Windows 版の設定の形へ写す。
    #
    # 中継（notify/usecase）と検証（config/usecase）は Windows 版の設定の型を受け取る。
    # 同じ処理を Frame 版でも使うために、この形へ直して渡す。
    def to_root : ::Config::Root
      root = ::Config::Root.new
      root.sinks = {"xsoverlay" => JSON.parse(%({"enabled": true}))}
      root.filter = ::Config::Filter.from_json(@filter.to_json)
      root.defaults = ::Config::Defaults.from_json(@defaults.to_json)
      root.rules = @rules.map { |rule| ::Config::Rule.from_json(rule.to_json) }
      root.sleep.manual_duration_h = @sleep.manual_duration_h
      root.sleep.schedule = ::Config::SleepSchedule.from_json(@sleep.schedule.to_json)
      root.update.channel = @update.channel
      root.log_level = @log_level
      root.language = @language
      root
    end

    # base から updated へ変わった項目だけを、disk へ載せた設定を返す。
    #
    # ダッシュボードで保存するときに使う。disk は設定ファイルのいまの内容である。
    # 配列（アプリ別ルール、フィルタの一覧）は、要素ごとではなく丸ごと 1 つの項目として扱う。
    def self.merge(base : Config, updated : Config, disk : Config) : Config
      merged = merge_json(JSON.parse(base.to_json), JSON.parse(updated.to_json), JSON.parse(disk.to_json))
      Config.from_json(merged.to_json)
    end

    private def self.merge_json(base : JSON::Any, updated : JSON::Any, disk : JSON::Any) : JSON::Any
      before, after, current = base.as_h?, updated.as_h?, disk.as_h?
      return updated unless before && after && current

      result = current.dup
      after.each do |key, value|
        was = before[key]?
        next if was == value

        now = current[key]?
        result[key] = was && now ? merge_json(was, value, now) : value
      end
      # 値を外した項目（アプリ別ルールの上書きをやめた、など）は、ファイルからも外す。
      before.each_key { |key| result.delete(key) unless after.has_key?(key) }
      JSON::Any.new(result)
    end

    # 複製を返す。下書きを作るときに使う。
    def copy : Config
      Config.from_json(to_json)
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
