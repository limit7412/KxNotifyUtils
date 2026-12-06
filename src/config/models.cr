require "json"

# 設定コンテキスト。
# 設定スキーマ（仕様書 5 章）の定義と、defaults と rules の継承解決を担う。
module Config
  # 表示時間の決め方（仕様書 4.3 節 手順 4）。
  enum TimeoutMode
    Fixed
    Dynamic
  end

  # フィルタの判定方向（仕様書 4.3 節 手順 1）。
  enum FilterMode
    Blacklist
    Whitelist
  end

  # dynamic モードでの表示時間の係数。
  struct DynamicTimeout
    include JSON::Serializable

    getter base : Float64
    getter reading_speed : Float64
    getter min : Float64
    getter max : Float64

    def initialize(@base = 2.0, @reading_speed = 12.0, @min = 3.0, @max = 15.0)
    end

    # 文字数から表示時間を求め、min と max でクランプする。
    def seconds_for(char_count : Int32) : Float64
      speed = @reading_speed <= 0.0 ? 1.0 : @reading_speed
      (@base + char_count / speed).clamp(@min, @max)
    end

    # 簡単設定で選べる係数の組（issue #45）。
    #
    # 4 つの係数を個別に決めるのは、表示時間を少し変えたいだけの利用者には重い。
    # 短いほうから長いほうへ 5 段階を並べ、どの文字数でも段階の順に表示時間が長くなるようにしてある。
    #
    # shortest は、テスト通知が fixed の既定と同じ 1 秒になるところを起点とする。
    # テスト通知の文字数では base + 文字数 / reading_speed が 1.0 を下回り、min でそこまで持ち上がる。
    # ここでの reading_speed は読字速度ではなく、1 秒延ばすのに要る文字数である。
    # 視界を塞がないことを優先する段階なので、実際に読み切れる速度より大きく取ってある。
    #
    # standard は Defaults の既定値と同じにする。
    # 係数を触っていない利用者に、選んだ覚えのないプリセットを表示しないためである。
    #
    # 係数は辞書の選択肢の見出し（settings.choice.dynamic_preset.*）と
    # docs/configuration.md にも書いてある。ここを変えるときは両方を合わせる。
    PRESETS = {
      "shortest" => DynamicTimeout.new(base: 0.0, reading_speed: 100.0, min: 1.0, max: 3.0),
      "short"    => DynamicTimeout.new(base: 1.0, reading_speed: 40.0, min: 2.0, max: 8.0),
      "standard" => DynamicTimeout.new(base: 2.0, reading_speed: 12.0, min: 3.0, max: 15.0),
      "long"     => DynamicTimeout.new(base: 3.0, reading_speed: 9.0, min: 5.0, max: 20.0),
      "longest"  => DynamicTimeout.new(base: 4.0, reading_speed: 6.0, min: 8.0, max: 30.0),
    }

    # 画面へ並べる順序。Hash はキーを入れた順に返す。
    PRESET_NAMES = PRESETS.keys

    def self.preset(name : String) : DynamicTimeout?
      PRESETS[name]?
    end

    # 今の係数と一致するプリセットの名前。どれとも一致しなければ nil を返す。
    #
    # 設定ファイルにはプリセット名ではなく係数の実値を書く。
    # 名前を持たせると、rules の係数ごとの上書きを解決する経路が名前と実値の 2 通りになり、
    # どちらが勝つかを決めなければならなくなる。
    # 画面は係数からここで名前を引き直し、一致しないものをカスタムとして扱う。
    def preset_name : String?
      PRESETS.each { |name, preset| return name if preset == self }
      nil
    end
  end

  # 本文の最大文字数として受け付ける範囲。
  # 設定編集ウィンドウの入力欄も同じ範囲を使う。
  MAX_BODY_LENGTH_RANGE = 0..5000

  # rules で dynamic_timeout の係数を部分的に上書きするための型。
  # 値を書いた係数だけが defaults を上書きし、書かなかった係数は defaults を継承する。
  #
  # 4 つまとまった DynamicTimeout をそのまま持たせるわけにはいかない。
  # 1 つの係数を変えたいだけでも残り 3 つが実値として固定され、
  # 以後 defaults を変えてもそのルールだけ追従しなくなるためである。
  struct DynamicTimeoutOverride
    include JSON::Serializable

    getter base : Float64?
    getter reading_speed : Float64?
    getter min : Float64?
    getter max : Float64?

    def initialize(@base = nil, @reading_speed = nil, @min = nil, @max = nil)
    end

    def empty? : Bool
      @base.nil? && @reading_speed.nil? && @min.nil? && @max.nil?
    end

    def resolve(defaults : DynamicTimeout) : DynamicTimeout
      DynamicTimeout.new(
        base: @base || defaults.base,
        reading_speed: @reading_speed || defaults.reading_speed,
        min: @min || defaults.min,
        max: @max || defaults.max,
      )
    end
  end

  # 通知の見た目と鳴り方を決める項目の集合。
  # defaults と rules はどちらもこの項目集合を持ち、rules 側は省略した項目を defaults から継承する。
  struct Resolved
    getter timeout_mode : TimeoutMode
    getter timeout : Float64
    getter dynamic_timeout : DynamicTimeout
    getter max_body_length : Int32
    getter title_template : String
    getter icon : String
    getter opacity : Float64
    getter volume : Float64
    getter sound : String

    def initialize(
      @timeout_mode : TimeoutMode,
      @timeout : Float64,
      @dynamic_timeout : DynamicTimeout,
      @max_body_length : Int32,
      @title_template : String,
      @icon : String,
      @opacity : Float64,
      @volume : Float64,
      @sound : String,
    )
    end
  end

  # defaults セクション。
  # 全項目に既定値を持ち、設定ファイルに書かれていない項目はその既定値になる。
  class Defaults
    include JSON::Serializable

    # 表示時間は既定で固定の 1 秒とする（issue #22）。
    # VR の視界に重なるため、読み切る時間より、視界を塞がない短さを優先する。
    # 文字数に応じて伸ばしたい場合は dynamic へ切り替える。係数はそのとき使う。
    property timeout_mode : TimeoutMode = TimeoutMode::Fixed
    property timeout : Float64 = 1.0
    property dynamic_timeout : DynamicTimeout = DynamicTimeout.new
    property max_body_length : Int32 = 200
    property title_template : String = "{app_name}: {title}"
    property icon : String = "app"
    # 既定でわずかに透ける（issue #22）。
    # 不透明のままだと、通知が出ている間その範囲の視界が完全に塞がる。
    property opacity : Float64 = 0.75
    property volume : Float64 = 0.5
    property sound : String = "default"

    def initialize
    end

    def to_resolved : Resolved
      Resolved.new(
        timeout_mode: @timeout_mode,
        timeout: @timeout,
        dynamic_timeout: @dynamic_timeout,
        max_body_length: @max_body_length,
        title_template: @title_template,
        icon: @icon,
        opacity: @opacity,
        volume: @volume,
        sound: @sound,
      )
    end
  end

  # rules の 1 項目。
  # 値を持つ項目だけが defaults を上書きし、nil の項目は defaults を継承する。
  class Rule
    include JSON::Serializable

    # マッチ条件は v1 では match_app_id のみとする。
    # ソース追加時に match_source を足せるよう、match_ プレフィックスを予約している（仕様書 5 章）。
    property match_app_id : String = ""

    property timeout_mode : TimeoutMode?
    property timeout : Float64?
    property dynamic_timeout : DynamicTimeoutOverride?
    property max_body_length : Int32?
    property title_template : String?
    property icon : String?
    property opacity : Float64?
    property volume : Float64?
    property sound : String?

    def initialize(@match_app_id : String = "")
    end

    def matches?(app_id : String) : Bool
      return false if @match_app_id.empty?
      app_id.starts_with?(@match_app_id)
    end

    def resolve(defaults : Defaults) : Resolved
      Resolved.new(
        timeout_mode: @timeout_mode || defaults.timeout_mode,
        timeout: @timeout || defaults.timeout,
        dynamic_timeout: @dynamic_timeout.try(&.resolve(defaults.dynamic_timeout)) || defaults.dynamic_timeout,
        max_body_length: @max_body_length || defaults.max_body_length,
        title_template: @title_template || defaults.title_template,
        icon: @icon || defaults.icon,
        opacity: @opacity || defaults.opacity,
        volume: @volume || defaults.volume,
        sound: @sound || defaults.sound,
      )
    end
  end

  # filter セクション。
  class Filter
    include JSON::Serializable

    property mode : FilterMode = FilterMode::Blacklist
    property apps : Array(String) = [] of String

    def initialize
    end

    # app_id の前方一致で中継可否を決める。
    def allow?(app_id : String) : Bool
      matched = @apps.any? { |prefix| !prefix.empty? && app_id.starts_with?(prefix) }
      @mode.blacklist? ? !matched : matched
    end
  end

  # steamvr セクション。
  # どれもアプリが書き込む記録であり、利用者が編集する項目ではない。
  class SteamVRSection
    include JSON::Serializable

    property auto_launch_registered : Bool = false
    property last_exe_path : String = ""

    # 自動起動の登録について一度でも決着がついたか。
    # 初回の自動登録を「設定ファイルが無いこと」で判断すると、
    # SteamVR を起動していない初回実行で設定ファイルだけができた場合に、
    # 一度も登録しないまま二度と登録を試さなくなる。
    # 逆に登録状態だけを見ると、利用者が解除した後で毎回登録し直してしまう。
    # そのため「決着がついたか」を別に持つ。
    property auto_launch_configured : Bool = false

    def initialize
    end
  end

  # SteamVR のダッシュボードに出すタブの設定。
  class DashboardSection
    include JSON::Serializable

    # タブを出すか。
    property enabled : Bool = true

    def initialize
    end
  end

  # 更新の確認の設定（issue #10）。
  class UpdateSection
    include JSON::Serializable

    property check_enabled : Bool = true

    # 追うチャンネル。"stable" は安定版だけ、"test" はプレリリースも見る。
    property channel : String = "stable"

    # バルーンで知らせ済みの版のタグ。
    #
    # アプリが書き込む記録であり、利用者が編集する項目ではない。
    # 起動のたびに知らせ直さないために残す。本体は SteamVR の自動起動で立ち上がるため、
    # 覚えておかないと VR を始めるたびに同じ更新のバルーンが出る。
    property notified_version : String = ""

    def initialize
    end
  end

  # 睡眠時の停止のスケジュール（issue #54）。
  #
  # 時刻は "HH:MM" の 24 時間表記で、ローカル時刻として読む。
  # 開始が終了より後なら日を跨ぐ範囲とする。23:00 から 07:00 のような寝る時間帯を 1 つで書くためである。
  class SleepSchedule
    include JSON::Serializable

    property enabled : Bool = false

    # end は Crystal の予約語であり、そのままでは名前にできない。
    # 対になる start も揃えて、キー名を明示した別名で持つ。
    @[JSON::Field(key: "start")]
    property start_time : String = "01:00"

    @[JSON::Field(key: "end")]
    property end_time : String = "08:00"

    def initialize
    end

    # "HH:MM" を 0 時からの分へ読み替える。形式に合わなければ nil を返す。
    #
    # 主ループの 1 拍ごとに呼ばれるため、正規表現を使わずに文字を直に見る。
    def self.parse_minutes(text : String) : Int32?
      return nil unless text.size == 5 && text[2] == ':'
      return nil unless {text[0], text[1], text[3], text[4]}.all?(&.ascii_number?)

      hour = text[0].to_i * 10 + text[1].to_i
      minute = text[3].to_i * 10 + text[4].to_i
      return nil unless hour < 24 && minute < 60
      hour * 60 + minute
    end

    # time がスケジュールの範囲に入っているか。
    #
    # 範囲は開始時刻を含み、終了時刻を含まない。
    # 無効なとき、時刻を読めないとき、開始と終了が同じときは、どの時刻も範囲に入らない。
    # 読めない時刻や同じ時刻は検証で弾いているが、手で書き換えた設定を読み直すまでの間に備える。
    def active?(time : Time) : Bool
      return false unless @enabled
      start = SleepSchedule.parse_minutes(@start_time)
      finish = SleepSchedule.parse_minutes(@end_time)
      return false unless start && finish
      return false if start == finish

      now = time.hour * 60 + time.minute
      if start < finish
        start <= now && now < finish
      else
        now >= start || now < finish
      end
    end

    # time より後で最初に来る終了時刻。終了時刻を読めなければ nil を返す。
    #
    # 範囲に入っているときは、その範囲が終わる時刻になる。
    # 手動のおやすみモードの期限と、起きた後に止めない期間の終わりに使う。
    # 日付は暦で 1 日進める。夏時間の切り替えがある地域で、24 時間足すと時刻がずれるためである。
    def next_end(time : Time) : Time?
      finish = SleepSchedule.parse_minutes(@end_time)
      return nil unless finish

      candidate = Time.local(time.year, time.month, time.day, finish // 60, finish % 60, location: time.location)
      candidate > time ? candidate : candidate.shift(days: 1)
    end
  end

  # OyasumiVR 連携の設定（issue #54）。
  class SleepOyasumiVR
    include JSON::Serializable

    property enabled : Bool = false

    # 睡眠モードを読みに行く間隔。
    # 切り替えに追従するまでの遅れはこの長さまでになる。
    property poll_interval_s : Int32 = 5

    def initialize
    end
  end

  # sleep セクション（issue #54）。
  # 睡眠中と判断する入力ごとに項目を持つ。
  class SleepSection
    include JSON::Serializable

    # トレイから始めたおやすみモードを続ける時間。
    # スケジュールが有効なら使わず、次の終了時刻までとする。
    property manual_duration_h : Int32 = 8

    property schedule : SleepSchedule = SleepSchedule.new

    property oyasumivr : SleepOyasumiVR = SleepOyasumiVR.new

    def initialize
    end
  end

  # 設定ファイル全体。
  #
  # sources と sinks は識別子をキーにした生の JSON として保持する。
  # 各アダプタが自分のキーだけを自分の設定型へ読み替えるため、
  # ソースやシンクを追加しても既存キーの互換が保たれる（仕様書 5 章）。
  class Root
    include JSON::Serializable

    property sources : Hash(String, JSON::Any) = {} of String => JSON::Any
    property sinks : Hash(String, JSON::Any) = {} of String => JSON::Any
    property filter : Filter = Filter.new
    property defaults : Defaults = Defaults.new
    property rules : Array(Rule) = [] of Rule
    property steamvr : SteamVRSection = SteamVRSection.new
    property dashboard : DashboardSection = DashboardSection.new
    property update : UpdateSection = UpdateSection.new
    property sleep : SleepSection = SleepSection.new
    property log_level : String = "info"
    # UI の言語。"auto" は OS の表示言語に従う。反映は次回の起動時である（issue #4）。
    property language : String = "auto"

    def initialize
    end

    # 設定ファイルが存在しないときに書き出す初期設定。
    def self.default : Root
      root = Root.new
      # 各セクションの既定値はアダプタの Settings と同じにする。
      # ここに書き出すのは、設定ファイルを開いた利用者が項目を見つけられるようにするためである。
      root.sources = {
        "windows"        => JSON.parse(%({"enabled": true, "polling_interval_ms": 500})),
        "service_status" => JSON.parse(<<-JSON),
          {
            "enabled": true,
            "polling_interval_s": 60,
            "degraded_for_s": 150,
            "major_outage_for_s": 30,
            "recovered_for_s": 90,
            "services": {
              "vrchat": true, "youtube": true, "steam": true,
              "booth": false, "discord": false, "cloudflare": false, "twitch": false
            },
            "feed_url": "https://vrc-status.oxymoron.link/v1/status.json"
          }
          JSON
        "system_health" => JSON.parse(<<-JSON),
          {
            "enabled": false,
            "polling_interval_s": 1,
            "providers": {"memory": true, "page_fault": true, "nvml": true, "vrcompositor": true},
            "alerts": {
              "memory.physical_usage": {
                "enabled": true, "threshold": 95, "for_s": 120,
                "clear_threshold": 90, "cooldown_s": 600, "notify_clear": false
              },
              "memory.commit_usage": {
                "enabled": true, "threshold": 90, "for_s": 60,
                "clear_threshold": 85, "cooldown_s": 600, "notify_clear": false
              },
              "memory.hard_faults": {
                "enabled": true, "threshold": 2000, "secondary_threshold": 90, "for_s": 60,
                "clear_threshold": 1000, "cooldown_s": 600, "notify_clear": false
              },
              "gpu.thermal_margin": {
                "enabled": true, "threshold": 4, "for_s": 60,
                "clear_threshold": 8, "cooldown_s": 600, "notify_clear": false
              },
              "gpu.cooling_saturated": {
                "enabled": true, "threshold": 6, "secondary_threshold": 95, "for_s": 60,
                "clear_threshold": 10, "cooldown_s": 600, "notify_clear": false
              },
              "gpu.thermal_throttle": {
                "enabled": true, "for_s": 0, "cooldown_s": 600, "notify_clear": false
              },
              "gpu.unresponsive": {
                "enabled": true, "threshold": 5, "for_s": 0,
                "clear_threshold": 1, "cooldown_s": 600, "notify_clear": false
              },
              "steamvr.gpu_wait_failures": {
                "enabled": true, "threshold": 4, "for_s": 0,
                "clear_threshold": 2, "cooldown_s": 600, "notify_clear": false
              }
            }
          }
          JSON
      }
      root.sinks = {
        "xsoverlay" => JSON.parse(
          %({"enabled": true, "transport": "websocket", "websocket_port": 42070, "udp_port": 42069,
             "destination": "auto", "host": "localhost", "frame_host": "frame.local",
             "frame_relay_port": 42071, "frame_token": ""})),
      }
      root
    end

    # rules を上から順に評価し、最初にマッチしたルールを採用する。
    # マッチしない場合は defaults をそのまま使う（仕様書 4.3 節 手順 2）。
    def resolve_rule(app_id : String) : Resolved
      if rule = @rules.find(&.matches?(app_id))
        rule.resolve(@defaults)
      else
        @defaults.to_resolved
      end
    end

    def source(id : String) : JSON::Any?
      @sources[id]?
    end

    def sink(id : String) : JSON::Any?
      @sinks[id]?
    end

    # 設定スナップショットの複製。
    # 反映はスナップショットの差し替えで行うため、部分的な書き換えは複製に対して行う（仕様書 4.8.2 節）。
    def dup_snapshot : Root
      Root.from_json(to_json)
    end

    # 通知先 1 つの設定のうち、渡したキーだけを差し替えた新しいスナップショットを返す。
    # 通知先のセクションが無ければ、渡したキーだけのセクションを作る。
    def with_sink_values(id : String, values : Hash(String, JSON::Any)) : Root
      copy = dup_snapshot
      section = copy.sinks[id]?.try(&.as_h?).try(&.dup) || {} of String => JSON::Any
      values.each { |key, value| section[key] = value }
      copy.sinks[id] = JSON::Any.new(section)
      copy
    end

    # 通知元 1 つの設定のうち、渡したキーだけを差し替えた新しいスナップショットを返す。
    # 通知元のセクションが無ければ、渡したキーだけのセクションを作る。
    def with_source_values(id : String, values : Hash(String, JSON::Any)) : Root
      copy = dup_snapshot
      section = copy.sources[id]?.try(&.as_h?).try(&.dup) || {} of String => JSON::Any
      values.each { |key, value| section[key] = value }
      copy.sources[id] = JSON::Any.new(section)
      copy
    end

    # 設定の中の 1 か所だけを差し替えた新しいスナップショットを返す。
    #
    # path は設定ファイルの中の場所を、外側のキーから順に並べたものである。
    # 途中のセクションが無ければ作る。型の合わない値を渡すと JSON::Error を投げる。
    def with_value(path : Array(String), value : JSON::Any) : Root
      tree = JSON.parse(to_json)
      node = tree
      path[0...-1].each do |key|
        hash = node.as_h
        child = hash[key]?
        unless child && child.as_h?
          child = JSON::Any.new({} of String => JSON::Any)
          hash[key] = child
        end
        node = child
      end
      node.as_h[path.last] = value
      Root.from_json(tree.to_json)
    end

    # 知らせ済みの版の記録だけを差し替えた新しいスナップショットを返す。
    def with_update_notified(tag : String) : Root
      copy = dup_snapshot
      copy.update.notified_version = tag
      copy
    end

    # SteamVR 登録の記録だけを差し替えた新しいスナップショットを返す。
    def with_steamvr(registered : Bool, exe_path : String, configured : Bool = true) : Root
      copy = dup_snapshot
      copy.steamvr.auto_launch_registered = registered
      copy.steamvr.last_exe_path = exe_path
      copy.steamvr.auto_launch_configured = configured
      copy
    end
  end
end
