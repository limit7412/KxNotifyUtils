require "log"
require "uing"
require "./i18n"
require "../config/models"
require "../config/usecase"
require "../notify/usecase"
require "../steamvr/usecase"
require "../win_notification/models"
require "../service_status/models"
require "../system_health/alert_form"
require "../system_health/models"
require "../system_health/rule_status"
require "../update/models"
require "../xsoverlay/models"
require "./paths"

module Runtime
  # 設定編集ウィンドウ（仕様書 4.8 節）。
  #
  # 入力値の受け渡しと表示だけを行い、検証と保存と反映は config/usecase に任せる。
  # 編集は設定スナップショットの複製に対して行い、保存が通ったときだけ現在の設定と入れ替わる。
  class SettingsWindow
    Log = ::Log.for("runtime")

    REPOSITORY_URL = "https://github.com/limit7412/KxNotifyUtils"

    # サードパーティライセンス表記をビルド時に実行ファイルへ取り込む。
    # 配布物は exe 1 ファイルで、同梱の LICENSE ファイルが存在しないため、
    # この画面が利用者から見えるライセンス表記の一次的な置き場所になる。
    THIRD_PARTY_NOTICES = {{ read_file("#{__DIR__}/../../THIRD-PARTY-NOTICES.md") }}

    TIMEOUT_MODES   = %w[dynamic fixed]
    FILTER_MODES    = %w[blacklist whitelist]
    TRANSPORTS      = %w[websocket udp]
    DESTINATIONS    = %w[auto pc frame]
    LOG_LEVELS      = %w[trace debug info notice warn error fatal none]
    LANGUAGES       = %w[auto ja en]
    UPDATE_CHANNELS = %w[stable test]

    # rules の 1 項目で上書きできるフィールドのうち、単独の値を持つもの。
    # どれも「上書きするか」のチェックと入力欄の組で編集するため、同じ形で扱う。
    RULE_FIELDS = %w[
      timeout_mode timeout max_body_length title_template icon opacity volume sound
    ]

    # dynamic_timeout は 4 つの係数をまとめた 1 つの値である。
    # 画面では係数ごとに編集し、1 つでも上書きされていれば、
    # 残りを既定の通知設定から埋めて 1 つの値として持たせる。
    DYNAMIC_TIMEOUT_FIELDS = %w[base reading_speed min max]

    # dynamic の簡単設定で選べるもの（issue #45）。
    # 係数の組であるプリセットに続けて、係数を自分で決めるためのカスタムを末尾へ置く。
    DYNAMIC_PRESET_CUSTOM = "custom"
    DYNAMIC_PRESETS       = ::Config::DynamicTimeout::PRESET_NAMES + [DYNAMIC_PRESET_CUSTOM]

    # 前後の空白に意味が無く、落として読むフィールド。
    TRIMMED_RULE_FIELDS = %w[timeout_mode timeout max_body_length opacity volume]

    # 画面に並べる上書き行。
    RULE_OVERRIDE_ROWS = RULE_FIELDS + DYNAMIC_TIMEOUT_FIELDS.map { |field| "dynamic_timeout.#{field}" }

    # 上書き行の見出しに使う辞書キー（issue #36）。
    # 生のフィールド名を並べず、既定の通知設定タブと同じ文言を使う。
    # timeout_mode だけは入力欄へ書くトークンが分かるよう、選択肢を添えた文言にする。
    # 行を足すときはここにも足す。漏れた行は今までどおりフィールド名がそのまま出る。
    RULE_FIELD_LABEL_KEYS = {
      "timeout_mode"                  => "settings.rules.field.timeout_mode",
      "timeout"                       => "settings.defaults.timeout",
      "max_body_length"               => "settings.defaults.max_body_length",
      "title_template"                => "settings.defaults.title_template",
      "icon"                          => "settings.defaults.icon",
      "opacity"                       => "settings.defaults.opacity",
      "volume"                        => "settings.defaults.volume",
      "sound"                         => "settings.defaults.sound",
      "dynamic_timeout.base"          => "settings.defaults.dynamic_base",
      "dynamic_timeout.reading_speed" => "settings.defaults.dynamic_reading_speed",
      "dynamic_timeout.min"           => "settings.defaults.dynamic_min",
      "dynamic_timeout.max"           => "settings.defaults.dynamic_max",
    }

    # 表示中に状態のラベルを映し直す間隔。
    # 通知アクセスの確かめ直しがソース側で 5 秒ごとなので、それより短くしても表示は変わらない。
    STATUS_REFRESH_INTERVAL = 2.seconds

    # システムヘルスの有効と無効のチェックを引く鍵。同じ項目を 2 つのタブに置くため 2 つある。
    HEALTH_ENABLED_KEY        = "sources.system_health.enabled"
    HEALTH_ENABLED_MIRROR_KEY = "sources.system_health.enabled.mirror"

    property on_request_steamvr_register : Proc(Nil) = -> { }
    property on_request_steamvr_unregister : Proc(Nil) = -> { }
    property on_open_notification_settings : Proc(Nil) = -> { }
    # 情報タブの「更新を確認」を押したとき。トレイメニューの同じ項目と同じ確認を行う。
    property on_request_update_check : Proc(Nil) = -> { }
    # 情報タブの取得・適用のボタンを押したとき（issue #10 第 2 段階）。
    property on_request_update_action : Proc(Nil) = -> { }
    # 通知先タブの「Steam Frame にインストール…」を押したとき。トレイメニューの同じ項目と同じ画面を開く。
    property on_open_frame_install : Proc(Nil) = -> { }

    def initialize(
      @config : ::Config::Usecase,
      @relay : Notify::RelayUsecase,
      @version : String,
      @access_status : Proc(String) = -> { I18n.t("status.unknown") },
      @steamvr_status : Proc(String) = -> { I18n.t("status.unknown") },
      # SteamVR につながっているか。登録と解除のボタンの有効・無効に使う。
      # OpenVR の IVRApplications は vrserver が動いていないと使えないため、
      # つながっていない間はどちらも通らない。
      @steamvr_connected : Proc(Bool) = -> { false },
      # 更新の確認の状態と、新しい版のリリースページ（issue #10）。
      # 版の比較は update コンテキストが持つため、結果だけを受け取る。
      @update_status : Proc(String) = -> { I18n.t("settings.about.update_unchecked") },
      # OyasumiVR 連携の状態（issue #54）。
      @oyasumivr_status : Proc(String) = -> { I18n.t("status.unknown") },
      # システムヘルスの今の計測値。文言の組み立ては composition root が持つ。
      @system_health_status : Proc(String) = -> { I18n.t("status.unknown") },
      # システムヘルスの規則ごとの状態。監視に使っている設定（保存済みのもの）での状態である。
      @system_health_rules : Proc(Array(SystemHealth::RuleStatus)) = -> { [] of SystemHealth::RuleStatus },
      @update_url : Proc(String?) = -> { nil.as(String?) },
      # 取得と適用の操作の、見出しと押せるかどうか（issue #10 第 2 段階）。
      # 何を押せるかは composition root が決める。
      @update_action : Proc({String, Bool}) = -> { {I18n.t("settings.about.update_download"), false} },
    )
      @window = nil.as(UIng::Window?)
      @draft = @config.current.dup_snapshot
      @rules = [] of ::Config::Rule
      @selected_rule = -1
      @controls = {} of String => UIng::Entry
      @checks = {} of String => UIng::Checkbox
      @combos = {} of String => UIng::Combobox
      @spins = {} of String => UIng::Spinbox
      @radios = {} of String => UIng::RadioButtons
      @sliders = {} of String => UIng::Slider
      # スライダの隣に出す現在値。代入では on_changed が動かないため、自分で書き直す。
      @slider_labels = {} of String => UIng::Label
      @rule_table = nil.as(UIng::Table?)
      @rule_model = nil.as(UIng::Table::Model?)
      # テーブルへ知らせてある行数。丸ごと入れ替えるときに、削除を何行ぶん伝えるかに使う。
      @rule_rows_notified = 0
      @filter_apps = nil.as(UIng::MultilineEntry?)
      @observed = nil.as(UIng::Combobox?)
      @external_change_label = nil.as(UIng::Label?)
      @access_label = nil.as(UIng::Label?)
      @steamvr_label = nil.as(UIng::Label?)
      @update_label = nil.as(UIng::Label?)
      @oyasumivr_label = nil.as(UIng::Label?)
      @health_label = nil.as(UIng::Label?)
      # 監視対象タブに出す、システムヘルスの状態の要約。
      @health_summary_label = nil.as(UIng::Label?)
      # 最上位のタブと、その中でのシステムヘルスのページの位置。
      # 監視対象タブのボタンから切り替えるために持つ。
      @main_tab = nil.as(UIng::Tab?)
      @health_tab_index = 0
      # 規則の id から、「現在の状態」のページにある状態と値のラベルを引く。
      @health_state_labels = {} of String => UIng::Label
      @health_value_labels = {} of String => UIng::Label
      @update_button = nil.as(UIng::Button?)
      @update_action_button = nil.as(UIng::Button?)
      @steamvr_register_button = nil.as(UIng::Button?)
      @steamvr_unregister_button = nil.as(UIng::Button?)
      # 未保存の変更があるまま閉じようとしたことを覚えておく。
      # 一度警告を出し、続けてもう一度閉じる操作をしたときに破棄する。
      @close_warned = false
      # 一覧の作り直しや選択の戻しで on_selected が動くのを抑える。
      @suppress_rule_selection = false
      # 「観測した app_id」に並べた順序。選択位置から app_id を引くために持つ。
      @observed_app_ids = [] of String
      # 画面で何かを編集したか。再表示のときに下書きを捨ててよいかの判断に使う。
      @dirty = false
      # 表示中の状態ラベルを次に映し直す時刻。
      @next_status_refresh = Time.monotonic
    end

    # トレイメニューから開く。既に開いていれば前面化するだけとする。
    def open : Nil
      if window = @window
        # 編集していなければ、閉じている間に変わった設定を読み直す。
        # 古い下書きのまま保存すると、外部で編集された内容を丸ごと上書きしてしまう。
        if @dirty
          notify_external_change if @draft.to_json != @config.current.to_json
        else
          reset_draft
        end

        # 閉じている間に観測したアプリも入力補助から選べるようにする。
        reload_observed_apps
        refresh_status
        window.show
        return
      end

      @close_warned = false
      @window = build_window
      reset_draft
      refresh_status
      @window.try(&.show)
    end

    # 下書きと入力欄を現在の設定へ戻す。
    # 開いたときと、未保存の変更を破棄して閉じたときに呼ぶ。
    private def reset_draft : Nil
      @draft = @config.current.dup_snapshot
      @rules = @draft.rules.map { |rule| ::Config::Rule.from_json(rule.to_json) }
      @selected_rule = @rules.empty? ? -1 : 0
      load_draft
      @dirty = false
      @external_change_label.try { |label| label.text = "" }
    end

    def open? : Bool
      !@window.nil?
    end

    # 外部エディタでの編集を取り込んだときに呼ぶ。
    #
    # 編集していなければ、読み直した内容をそのまま映す。
    # 古い下書きを残すと、あとで一項目だけ直して保存したときに、
    # 外部で変えた他の項目まで古い値へ戻してしまう。
    #
    # 編集中なら破棄せず、変更があったことだけを知らせて利用者に選ばせる。
    def notify_external_change : Nil
      return unless @window

      unless @dirty
        reset_draft
        return
      end

      @external_change_label.try do |label|
        label.text = I18n.t("settings.external_change")
      end
    end

    private def build_window : UIng::Window
      # ルールタブは左右 2 列で、640 では上書き行の入力欄が狭くなる（issue #36）。
      window = UIng::Window.new(I18n.t("settings.window_title"), 720, 600, false)
      window.margined = true

      root = UIng::Box.new(:vertical, padded: true)
      tab = UIng::Tab.new
      tab.append(I18n.t("settings.tab.general"), build_general_tab)
      tab.append(I18n.t("settings.tab.sleep"), build_sleep_tab)
      tab.append(I18n.t("settings.tab.sources"), build_sources_tab)
      @health_tab_index = tab.num_pages
      tab.append(I18n.t("settings.tab.health"), build_health_tab)
      tab.append(I18n.t("settings.tab.sinks"), build_sinks_tab)
      tab.append(I18n.t("settings.tab.defaults"), build_defaults_tab)
      tab.append(I18n.t("settings.tab.rules"), build_rules_tab)
      tab.append("SteamVR", build_steamvr_tab)
      tab.append(I18n.t("settings.tab.about"), build_about_tab)
      tab.num_pages.times { |index| tab.set_margined(index, true) }
      @main_tab = tab
      root.append(tab, true)

      external_change_label = UIng::Label.new("")
      @external_change_label = external_change_label
      root.append(external_change_label, false)
      root.append(build_footer(window), false)

      window.child = root
      window.on_closing do
        request_close(window)
        false
      end
      window
    end

    private def build_footer(window : UIng::Window) : UIng::Box
      footer = UIng::Box.new(:horizontal, padded: true)

      test = UIng::Button.new(I18n.t("settings.footer.send_test"))
      test.on_clicked { send_test(window) }
      footer.append(test, false)

      spacer = UIng::Label.new("")
      footer.append(spacer, true)

      save = UIng::Button.new(I18n.t("settings.footer.save"))
      save.on_clicked { save(window) }
      footer.append(save, false)

      close = UIng::Button.new(I18n.t("settings.footer.close"))
      close.on_clicked { request_close(window) }
      footer.append(close, false)
      footer
    end

    private def build_general_tab : UIng::Box
      box = UIng::Box.new(:vertical, padded: true)
      form = UIng::Form.new(padded: true)
      form.append(I18n.t("settings.general.log_level"), combo("log_level", LOG_LEVELS), false)
      form.append(I18n.t("settings.general.language"), combo("language", LANGUAGES), false)
      box.append(form, false)
      box.append(UIng::Label.new(I18n.t("settings.general.language_note")), false)

      # 更新にかかわる項目は 1 つの枠へ寄せる（issue #36）。
      # ログや言語の間に散らばっていると、チャンネルと自動確認が対になっていることが読めない。
      group = UIng::Group.new(I18n.t("settings.general.update_group"), margined: true)
      inner = UIng::Box.new(:vertical, padded: true)
      inner.append(check("update.check_enabled", I18n.t("settings.general.update_check")), false)
      update_form = UIng::Form.new(padded: true)
      update_form.append(
        I18n.t("settings.general.update_channel"),
        radio("update_channel", choices("update_channel", UPDATE_CHANNELS)),
        false,
      )
      inner.append(update_form, false)
      group.child = inner
      box.append(group, false)
      box
    end

    # 睡眠時の停止（issue #54）。
    # スケジュール、おやすみモード、OyasumiVR の 3 つが揃い、全般タブの 1 枠には収まらなくなったため、
    # 独立したタブへ移し、止める仕組みごとに枠を分ける。
    private def build_sleep_tab : UIng::Box
      box = UIng::Box.new(:vertical, padded: true)
      box.append(build_sleep_schedule_group, false)
      box.append(build_sleep_manual_group, false)
      box.append(build_sleep_oyasumivr_group, false)
      box
    end

    # 時刻はテキストで受け、形式は保存時の検証で確かめる。
    # libui-ng の時刻ピッカーは Windows で秒まで出し、分までしか使わない設定には合わない。
    private def build_sleep_schedule_group : UIng::Group
      group = UIng::Group.new(I18n.t("settings.sleep.schedule_group"), margined: true)
      inner = UIng::Box.new(:vertical, padded: true)
      inner.append(check("sleep.schedule.enabled", I18n.t("settings.sleep.schedule_enabled")), false)
      form = UIng::Form.new(padded: true)
      form.append(I18n.t("settings.sleep.schedule_start"), entry("sleep.schedule.start"), false)
      form.append(I18n.t("settings.sleep.schedule_end"), entry("sleep.schedule.end"), false)
      inner.append(form, false)
      inner.append(UIng::Label.new(I18n.t("settings.sleep.schedule_note")), false)
      group.child = inner
      group
    end

    # 取得先の切り替えを画面に出すか。
    #
    # プレリリースと手元のビルドでは出す。集約サーバーの変更を dev の配信で確かめるために使う。
    # 安定版では出さない。ただし取得先が既に prod でなければ出す。プレリリースで dev へ向けたまま
    # 安定版へ更新すると、画面から prod へ戻す手段が無くなるためである。
    # 判定はウィンドウを組み立てるときの一度だけで、開いているあいだに出し入れはしない。
    private def show_feed_environment? : Bool
      stable = Update::Version.parse?(@version).try(&.stable?) || false
      return true unless stable

      status = ServiceStatus::Settings.from_section(@draft.source(ServiceStatus::SOURCE_ID))
      status.feed_environment != "prod"
    end

    private def build_sleep_manual_group : UIng::Group
      group = UIng::Group.new(I18n.t("settings.sleep.manual_group"), margined: true)
      inner = UIng::Box.new(:vertical, padded: true)
      form = UIng::Form.new(padded: true)
      form.append(I18n.t("settings.sleep.manual_duration"), spin("sleep.manual_duration_h", 1, 24), false)
      inner.append(form, false)
      inner.append(UIng::Label.new(I18n.t("settings.sleep.manual_note")), false)
      group.child = inner
      group
    end

    private def build_sleep_oyasumivr_group : UIng::Group
      group = UIng::Group.new("OyasumiVR", margined: true)
      inner = UIng::Box.new(:vertical, padded: true)
      inner.append(check("sleep.oyasumivr.enabled", I18n.t("settings.sleep.oyasumivr_enabled")), false)
      form = UIng::Form.new(padded: true)
      form.append(
        I18n.t("settings.sleep.oyasumivr_interval"),
        spin("sleep.oyasumivr.poll_interval_s", 1, 60),
        false,
      )
      inner.append(form, false)
      oyasumivr_label = UIng::Label.new(
        I18n.t("settings.sleep.oyasumivr_status", {"status" => I18n.t("status.unknown")}))
      @oyasumivr_label = oyasumivr_label
      inner.append(oyasumivr_label, false)
      inner.append(UIng::Label.new(I18n.t("settings.sleep.oyasumivr_note")), false)
      group.child = inner
      group
    end

    private def build_sources_tab : UIng::Box
      box = UIng::Box.new(:vertical, padded: true)

      group = UIng::Group.new(I18n.t("settings.sources.windows_group"), margined: true)
      inner = UIng::Box.new(:vertical, padded: true)
      inner.append(check("sources.windows.enabled", I18n.t("settings.sources.enable")), false)

      form = UIng::Form.new(padded: true)
      form.append(I18n.t("settings.sources.polling_interval"), spin("sources.windows.polling_interval_ms", 100, 5000), false)
      inner.append(form, false)

      access_label = UIng::Label.new(
        I18n.t("settings.sources.access_status", {"status" => I18n.t("status.unknown")}))
      @access_label = access_label
      inner.append(access_label, false)

      open_settings = UIng::Button.new(I18n.t("settings.sources.open_windows_settings"))
      open_settings.on_clicked { @on_open_notification_settings.call }
      inner.append(open_settings, false)

      group.child = inner
      box.append(group, false)
      box.append(build_service_status_group, false)
      box.append(build_system_health_group, false)
      box
    end

    # システムヘルス。
    #
    # ここに置くのは有効と無効、状態の要約、システムヘルスタブを開くボタンだけである。
    # 規則ごとの数値まで並べると、他のソースの枠と合わせて窓の高さに収まらない。
    # 有効と無効は、他のソースと同じ場所で切り替えられるようにここにも置く。
    # システムヘルスタブにも同じチェックがあり、片方を変えるともう片方も変わる。
    private def build_system_health_group : UIng::Group
      group = UIng::Group.new(I18n.t("settings.sources.system_health_group"), margined: true)
      inner = UIng::Box.new(:vertical, padded: true)
      inner.append(health_enabled_check(HEALTH_ENABLED_KEY, HEALTH_ENABLED_MIRROR_KEY), false)

      row = UIng::Box.new(:horizontal, padded: true)
      summary = UIng::Label.new(I18n.t("settings.sources.system_health_stopped"))
      @health_summary_label = summary
      row.append(summary, true)
      row.append(
        button(I18n.t("settings.sources.system_health_open")) do
          @main_tab.try { |tab| tab.selected = @health_tab_index }
        end,
        false,
      )
      inner.append(row, false)

      group.child = inner
      group
    end

    # システムヘルスの有効と無効のチェック。監視対象タブとシステムヘルスタブに 1 つずつ置く。
    #
    # 設定の項目は 1 つなので、片方を切り替えたらもう片方へ同じ値を写す。
    # 保存のときに読むのは監視対象タブの側だけである。
    private def health_enabled_check(key : String, other : String) : UIng::Checkbox
      check(key, I18n.t("settings.sources.enable"), -> { set_check(other, checked?(key)) })
    end

    # 監視対象タブに出す、システムヘルスの状態の要約。
    private def health_summary_text(statuses : Array(SystemHealth::RuleStatus)) : String
      summary = SystemHealth::RuleStatus.summary(statuses)
      return I18n.t("settings.sources.system_health_stopped") unless summary.monitoring
      I18n.t("settings.sources.system_health_monitoring", {
        "firing"  => summary.firing.to_s,
        "pending" => summary.pending.to_s,
      })
    end

    # 外部サービスの障害検知（issue #5）。
    # 取得先は、普段の利用では画面に出さない。動作を確かめるために向け直す項目であり、
    # 普段の利用で触る項目ではないためである。出す条件は show_feed_environment? にある。
    private def build_service_status_group : UIng::Group
      group = UIng::Group.new(I18n.t("settings.sources.service_status_group"), margined: true)
      inner = UIng::Box.new(:vertical, padded: true)
      # β版の注意書きは項目より先に置く。有効にする前に読んでもらうためである。
      inner.append(UIng::Label.new(I18n.t("settings.sources.service_status_beta_note")), false)
      inner.append(check("sources.service_status.enabled", I18n.t("settings.sources.enable")), false)

      form = UIng::Form.new(padded: true)
      range = ServiceStatus::Settings::POLLING_INTERVAL_RANGE
      form.append(
        I18n.t("settings.sources.service_status_interval"),
        spin("sources.service_status.polling_interval_s", range.begin, range.end),
        false,
      )
      if show_feed_environment?
        form.append(
          I18n.t("settings.sources.service_status_feed"),
          radio(
            "sources.service_status.feed_environment",
            choices("service_status_feed", ServiceStatus::Settings::FEED_ENVIRONMENTS),
          ),
          false,
        )
      end
      inner.append(form, false)

      inner.append(UIng::Label.new(I18n.t("settings.sources.service_status_services")), false)
      ServiceStatus::KNOWN_SERVICES.each do |id, name|
        inner.append(check("sources.service_status.services.#{id}", name), false)
      end
      # 何を知らせるかの説明文は置かない。取得元のページとリポジトリを開けば分かる。
      inner.append(
        button(I18n.t("settings.sources.service_status_open_page", {"url" => ServiceStatus::PAGE_URL})) do
          open_url(ServiceStatus::PAGE_URL)
        end,
        false,
      )
      inner.append(
        button(I18n.t("settings.about.open_repository", {"url" => ServiceStatus::REPOSITORY_URL})) do
          open_url(ServiceStatus::REPOSITORY_URL)
        end,
        false,
      )

      group.child = inner
      group
    end

    # システムヘルスの規則と状態。
    #
    # 有効と無効は監視対象タブの枠にある。
    # 取得元（providers）の有効と無効は画面に出さない。規則を無効にすれば同じ結果になり、
    # 取得そのものを止めたい場面は設定ファイルで足りる。
    private def build_health_tab : UIng::Box
      box = UIng::Box.new(:vertical, padded: true)
      box.append(UIng::Label.new(I18n.t("settings.health.trial_note")), false)
      box.append(health_enabled_check(HEALTH_ENABLED_MIRROR_KEY, HEALTH_ENABLED_KEY), false)

      form = UIng::Form.new(padded: true)
      range = SystemHealth::Settings::POLLING_INTERVAL_RANGE
      form.append(
        I18n.t("settings.health.interval"),
        spin("sources.system_health.polling_interval_s", range.begin, range.end),
        false,
      )
      box.append(form, false)

      health_label = UIng::Label.new(
        I18n.t("settings.health.status", {"status" => I18n.t("status.unknown")}))
      @health_label = health_label
      box.append(health_label, false)

      # 規則ごとにページを分ける。規則は同梱のものに限られ、増減しない。
      # 入力欄は幅を取るため、全規則を 1 枚に並べると窓に収まらない。
      rules = UIng::Tab.new
      rules.append(I18n.t("settings.health.overview"), build_health_overview_page)
      SystemHealth::RULES.each do |definition|
        rules.append(health_rule_label(definition.id), build_health_rule_page(definition))
      end
      rules.num_pages.times { |index| rules.set_margined(index, true) }
      box.append(rules, false)

      box.append(UIng::Label.new(I18n.t("settings.health.clear_note")), false)
      box.append(UIng::Label.new(I18n.t("settings.health.gpu_note")), false)
      box
    end

    # 全規則の今の状態と計測値を並べるページ。
    #
    # 規則ごとのページへ分けて置くと、どの規則が警告中かを知るのにページを順に開くことになる。
    # 状態と値を 2 行に分けるのは、1 行に並べると窓の幅に収まらないためである。
    private def build_health_overview_page : UIng::Box
      page = UIng::Box.new(:vertical, padded: true)
      page.append(UIng::Label.new(I18n.t("settings.health.overview_note")), false)

      form = UIng::Form.new(padded: true)
      SystemHealth::RULES.each do |definition|
        cell = UIng::Box.new(:vertical, padded: false)
        state = UIng::Label.new(I18n.t("settings.health.state.stopped"))
        value = UIng::Label.new("")
        @health_state_labels[definition.id] = state
        @health_value_labels[definition.id] = value
        cell.append(state, false)
        cell.append(value, false)
        form.append(health_rule_label(definition.id), cell, false)
      end
      page.append(form, false)
      page
    end

    # 規則の状態を、一覧の 1 行目に出す文言にする。
    private def health_state_text(status : SystemHealth::RuleStatus) : String
      I18n.t("settings.health.state.#{status.state.to_s.downcase}", status.placeholders)
    end

    # 規則の計測値としきい値を、一覧の 2 行目に出す文言にする。
    #
    # 計測値が 0 か 1 の規則は、数値の代わりに「作動中」のような語を出す。
    private def health_value_text(status : SystemHealth::RuleStatus) : String
      values = status.placeholders
      unless status.rule.definition.threshold_adjustable?
        flag = status.flag?
        values["value"] = if flag.nil?
                            SystemHealth::RuleStatus::UNKNOWN_VALUE
                          else
                            I18n.t("settings.health.flag.#{flag ? "on" : "off"}")
                          end
      end
      I18n.t("settings.health.current.#{status.rule.id}", values)
    end

    # 規則 1 件のページ。その規則に意味のある項目だけを並べる。
    private def build_health_rule_page(definition : SystemHealth::RuleDefinition) : UIng::Box
      key = "health.#{definition.id}"
      page = UIng::Box.new(:vertical, padded: true)
      page.append(UIng::Label.new(I18n.t("settings.health.description.#{definition.id}")), false)
      page.append(check("#{key}.enabled", I18n.t("settings.health.enabled")), false)

      form = UIng::Form.new(padded: true)
      # 計測値が 0 か 1 の規則には、しきい値の欄を置かない。
      if definition.threshold_adjustable?
        form.append(I18n.t("settings.health.threshold.#{definition.id}"), entry("#{key}.threshold"), false)
      end
      if definition.secondary
        form.append(
          I18n.t("settings.health.secondary.#{definition.id}"), entry("#{key}.secondary_threshold"), false)
      end
      if definition.threshold_adjustable?
        form.append(I18n.t("settings.health.clear_threshold"), entry("#{key}.clear_threshold"), false)
      end
      for_range = SystemHealth::Settings::FOR_RANGE
      form.append(I18n.t("settings.health.for_s"), spin("#{key}.for_s", for_range.begin, for_range.end), false)
      cooldown_range = SystemHealth::Settings::COOLDOWN_RANGE
      form.append(
        I18n.t("settings.health.cooldown_s"),
        spin("#{key}.cooldown_s", cooldown_range.begin, cooldown_range.end),
        false,
      )
      page.append(form, false)
      page.append(check("#{key}.notify_clear", I18n.t("settings.health.notify_clear")), false)
      page
    end

    private def health_rule_label(id : String) : String
      I18n.t("settings.health.rule.#{id}")
    end

    private def build_sinks_tab : UIng::Box
      box = UIng::Box.new(:vertical, padded: true)

      group = UIng::Group.new("XSOverlay", margined: true)
      inner = UIng::Box.new(:vertical, padded: true)
      inner.append(check("sinks.xsoverlay.enabled", I18n.t("settings.sinks.enable")), false)

      form = UIng::Form.new(padded: true)
      form.append(
        I18n.t("settings.sinks.destination"),
        combo("sinks.xsoverlay.destination", choices("destination", DESTINATIONS)),
        false,
      )
      form.append(
        I18n.t("settings.sinks.transport"),
        radio("sinks.xsoverlay.transport", choices("transport", TRANSPORTS)),
        false,
      )
      form.append(I18n.t("settings.sinks.host"), entry("sinks.xsoverlay.host"), false)
      form.append(I18n.t("settings.sinks.websocket_port"), spin("sinks.xsoverlay.websocket_port", 1, 65535), false)
      form.append(I18n.t("settings.sinks.udp_port"), spin("sinks.xsoverlay.udp_port", 1, 65535), false)
      form.append(I18n.t("settings.sinks.frame_host"), entry("sinks.xsoverlay.frame_host"), false)
      form.append(
        I18n.t("settings.sinks.frame_relay_port"), spin("sinks.xsoverlay.frame_relay_port", 1, 65535), false)
      form.append(I18n.t("settings.sinks.frame_token"), entry("sinks.xsoverlay.frame_token"), false)
      inner.append(form, false)
      inner.append(UIng::Label.new(I18n.t("settings.sinks.frame_note")), false)
      inner.append(build_frame_install_row, false)

      group.child = inner
      box.append(group, false)
      box
    end

    # Frame 版を入れる画面への入口。手順はこのウィンドウに持たせず、専用のウィンドウを開くだけにする。
    # 押した時点で Frame へ変更が入る操作であり、保存を押すまで何も起きないこの画面の欄とは扱いが違う。
    private def build_frame_install_row : UIng::Box
      row = UIng::Box.new(:horizontal, padded: true)
      row.append(button(I18n.t("tray.menu.frame_install")) { @on_open_frame_install.call }, false)
      row.append(UIng::Label.new(I18n.t("settings.sinks.frame_install_note")), false)
      row
    end

    private def build_defaults_tab : UIng::Box
      box = UIng::Box.new(:vertical, padded: true)

      form = UIng::Form.new(padded: true)
      form.append(
        I18n.t("settings.defaults.timeout_mode"),
        radio("defaults.timeout_mode", choices("timeout_mode", TIMEOUT_MODES), -> { update_timeout_inputs }),
        false,
      )
      form.append(I18n.t("settings.defaults.timeout"), entry("defaults.timeout"), false)
      form.append(
        I18n.t("settings.defaults.dynamic_preset"),
        combo("defaults.dynamic_preset", choices("dynamic_preset", DYNAMIC_PRESETS), -> { apply_dynamic_preset }),
        false,
      )
      form.append(I18n.t("settings.defaults.dynamic_base"), entry("defaults.dynamic_timeout.base"), false)
      form.append(I18n.t("settings.defaults.dynamic_reading_speed"), entry("defaults.dynamic_timeout.reading_speed"), false)
      form.append(I18n.t("settings.defaults.dynamic_min"), entry("defaults.dynamic_timeout.min"), false)
      form.append(I18n.t("settings.defaults.dynamic_max"), entry("defaults.dynamic_timeout.max"), false)
      form.append(
        I18n.t("settings.defaults.max_body_length"),
        spin("defaults.max_body_length", ::Config::MAX_BODY_LENGTH_RANGE.begin, ::Config::MAX_BODY_LENGTH_RANGE.end),
        false,
      )
      form.append(I18n.t("settings.defaults.title_template"), entry("defaults.title_template"), false)
      form.append(I18n.t("settings.defaults.icon"), entry("defaults.icon"), false)
      form.append(I18n.t("settings.defaults.opacity"), slider_row("defaults.opacity"), false)
      form.append(I18n.t("settings.defaults.volume"), slider_row("defaults.volume"), false)
      form.append(I18n.t("settings.defaults.sound"), entry("defaults.sound"), false)
      box.append(form, false)

      box.append(UIng::Label.new(I18n.t("settings.defaults.note")), false)
      box
    end

    private def build_rules_tab : UIng::Box
      box = UIng::Box.new(:horizontal, padded: true)

      left = UIng::Box.new(:vertical, padded: true)
      left.append(UIng::Label.new(I18n.t("settings.rules.list_label")), false)
      left.append(build_rule_table, true)

      buttons = UIng::Box.new(:horizontal, padded: true)
      buttons.append(button(I18n.t("settings.rules.add")) { add_rule }, false)
      buttons.append(button(I18n.t("settings.rules.remove")) { remove_rule }, false)
      buttons.append(button(I18n.t("settings.rules.move_up")) { move_rule(-1) }, false)
      buttons.append(button(I18n.t("settings.rules.move_down")) { move_rule(1) }, false)
      left.append(buttons, false)

      left.append(UIng::Label.new(I18n.t("settings.rules.observed")), false)
      observed = UIng::Combobox.new
      @observed = observed
      left.append(observed, false)
      left.append(button(I18n.t("settings.rules.apply_observed")) { apply_observed_app }, false)

      filter_group = UIng::Group.new(I18n.t("settings.rules.filter_group"), margined: true)
      filter_box = UIng::Box.new(:vertical, padded: true)
      filter_form = UIng::Form.new(padded: true)
      filter_form.append(
        I18n.t("settings.rules.filter_mode"),
        radio("filter.mode", choices("filter_mode", FILTER_MODES)),
        false,
      )
      filter_box.append(filter_form, false)
      filter_box.append(UIng::Label.new(I18n.t("settings.rules.filter_apps")), false)
      filter_apps = UIng::MultilineEntry.new
      # 他の入力部品と同じく、編集したら閉じる確認をやり直す。
      filter_apps.on_changed { mark_dirty }
      @filter_apps = filter_apps
      filter_box.append(filter_apps, true)
      filter_group.child = filter_box
      left.append(filter_group, true)

      box.append(left, true)
      box.append(build_rule_form, true)
      box
    end

    # ルールの一覧（issue #36 Phase 2）。
    #
    # ドロップダウンでは開くまで全体が見えず、並べ替えの結果もその場で見えなかった。
    # テーブルなら全ルールと、どのルールがいくつ上書きしているかまでが常に見える。
    #
    # モデルは行数とセルの中身を、このインスタンスの @rules から読む。
    # 行の増減は reload_rule_list が通知で伝える。
    #
    # ハンドラとモデルはインスタンス変数が生かし続ける。
    # テーブルより先にモデルが回収されると、描画のたびの呼び出しが宙を指す。
    private def build_rule_table : UIng::Table
      handler = UIng::Table::Model::Handler.new
      handler.num_columns { 3 }
      handler.column_type { |_column| UIng::Table::Value::Type::String }
      handler.num_rows { @rules.size }
      handler.cell_value { |row, column| UIng::Table::Value.new(rule_cell(row, column)) }

      model = UIng::Table::Model.new(handler)
      @rule_model = model

      table = UIng::Table.new(model)
      @rule_table = table
      table.selection_mode = UIng::Table::Selection::Mode::ZeroOrOne
      table.append_text_column(I18n.t("settings.rules.column.order"), 0, -1)
      table.append_text_column(I18n.t("settings.rules.match_app_id"), 1, -1)
      table.append_text_column(I18n.t("settings.rules.column.overrides"), 2, -1)

      table.on_selection_changed do |selection|
        next if @suppress_rule_selection

        handle_rule_selection(selection.num_rows > 0 ? selection.rows.first : -1)
      end
      table
    end

    # 一覧のセルの文字列。
    #
    # 行の範囲は自分で確かめる。削除を伝えてから描き直すまでの間に
    # 消えた行を聞かれることがあり、そのときは空で答える。
    private def rule_cell(row : Int32, column : Int32) : String
      rule = @rules[row]?
      return "" unless rule

      case column
      when 0 then (row + 1).to_s
      when 1 then rule.match_app_id.empty? ? I18n.t("settings.rules.unset") : rule.match_app_id
      else        RULE_OVERRIDE_ROWS.count { |field| !rule_field(rule, field).nil? }.to_s
      end
    end

    # 一覧で別のルールが選ばれた。編集中の入力を書き戻してから切り替える。
    private def handle_rule_selection(index : Int32) : Nil
      return if index == @selected_rule

      errors = [] of String
      flush_rule_form(errors)
      if errors.empty?
        @selected_rule = index
        # 書き戻した match_app_id と上書きの数を一覧へ反映する。
        reload_rule_list
        load_rule_form
      else
        # 読めない入力を持ったまま切り替えると、その入力が失われる。
        # 選択を戻し、直してもらう。
        @window.try(&.msg_box_error(I18n.t("settings.rules.cannot_switch"), errors.join("\n")))
        restore_rule_selection
      end
    end

    private def build_rule_form : UIng::Box
      right = UIng::Box.new(:vertical, padded: true)
      right.append(UIng::Label.new(I18n.t("settings.rules.selected")), false)

      form = UIng::Form.new(padded: true)
      form.append(I18n.t("settings.rules.match_app_id"), entry("rule.match_app_id"), false)
      right.append(form, false)

      right.append(UIng::Label.new(I18n.t("settings.rules.inherit_note")), false)
      RULE_OVERRIDE_ROWS.each do |field|
        row = UIng::Box.new(:horizontal, padded: true)
        row.append(check("rule.override.#{field}", rule_row_label(field), -> { update_rule_field_state(field) }), false)
        row.append(entry("rule.#{field}"), true)
        right.append(row, false)
      end
      right
    end

    private def build_steamvr_tab : UIng::Box
      box = UIng::Box.new(:vertical, padded: true)
      steamvr_label = UIng::Label.new(
        I18n.t("settings.steamvr.status", {"status" => I18n.t("status.unknown")}))
      @steamvr_label = steamvr_label
      box.append(steamvr_label, false)

      # SteamVR につながっていない間は押せなくする。
      #
      # 登録も解除も OpenVR の IVRApplications を通るため、つながっていなければ
      # 必ず失敗する。押せてしまうと、黙って失敗してエラー通知が出るだけになり、
      # 何が足りないのかが画面から読めない。
      #
      # 押せるかどうかは refresh_status が一定間隔で映し直す。
      # ここでは押せない状態で作る。開いた直後に一瞬押せて見えるのを避ける。
      register = button(I18n.t("settings.steamvr.register")) { @on_request_steamvr_register.call; refresh_status }
      unregister = button(I18n.t("settings.steamvr.unregister")) { @on_request_steamvr_unregister.call; refresh_status }
      register.disable
      unregister.disable
      @steamvr_register_button = register
      @steamvr_unregister_button = unregister

      buttons = UIng::Box.new(:horizontal, padded: true)
      buttons.append(register, false)
      buttons.append(unregister, false)
      box.append(buttons, false)

      box.append(UIng::Label.new(I18n.t("settings.steamvr.note")), false)

      box.append(check("dashboard.enabled", I18n.t("settings.steamvr.dashboard")), false)
      box.append(UIng::Label.new(I18n.t("settings.steamvr.dashboard_note")), false)
      box
    end

    private def build_about_tab : UIng::Box
      box = UIng::Box.new(:vertical, padded: true)
      box.append(UIng::Label.new("KxNotifyUtils #{@version}"), false)
      box.append(button(I18n.t("settings.about.open_repository", {"url" => REPOSITORY_URL})) { open_repository }, false)

      # 版の表示・更新・ライセンスの 3 つは別の話なので、区切りを入れる（issue #36）。
      box.append(UIng::Separator.new(:horizontal), false)

      update_label = UIng::Label.new(@update_status.call)
      @update_label = update_label
      box.append(update_label, false)

      # トレイメニューを開かなくても確かめられるようにする。結果は上の表示とバルーンに出る。
      box.append(button(I18n.t("tray.menu.check_update")) { @on_request_update_check.call }, false)

      # 新しい版が無いうちは押せない。開く先が無いためである。
      update_button = button(I18n.t("settings.about.update_open")) { open_update_page }
      update_button.disable
      @update_button = update_button
      box.append(update_button, false)

      # 取得と適用。押せるものが無いうちは表示を残したまま押せなくする。
      # 隠して出し直すと、押そうとした瞬間にボタンの位置が動く。
      action_button = button(I18n.t("settings.about.update_download")) { @on_request_update_action.call }
      action_button.disable
      @update_action_button = action_button
      box.append(action_button, false)

      box.append(UIng::Separator.new(:horizontal), false)
      box.append(UIng::Label.new(I18n.t("settings.about.licenses")), false)

      notices = UIng::MultilineEntry.new
      notices.text = THIRD_PARTY_NOTICES
      notices.read_only = true
      box.append(notices, true)
      box
    end

    # 編集中の下書きを画面へ流し込む。
    private def load_draft : Nil
      set_choice("log_level", LOG_LEVELS, @draft.log_level)
      set_choice("language", LANGUAGES, @draft.language)
      set_choice("update_channel", UPDATE_CHANNELS, @draft.update.channel)
      set_check("update.check_enabled", @draft.update.check_enabled)
      set_check("dashboard.enabled", @draft.dashboard.enabled)
      set_check("sleep.schedule.enabled", @draft.sleep.schedule.enabled)
      set_text("sleep.schedule.start", @draft.sleep.schedule.start_time)
      set_text("sleep.schedule.end", @draft.sleep.schedule.end_time)
      set_spin("sleep.manual_duration_h", @draft.sleep.manual_duration_h)
      set_check("sleep.oyasumivr.enabled", @draft.sleep.oyasumivr.enabled)
      set_spin("sleep.oyasumivr.poll_interval_s", @draft.sleep.oyasumivr.poll_interval_s)

      windows = WinNotification::Settings.from_section(@draft.source(WinNotification::SOURCE_ID))
      set_check("sources.windows.enabled", windows.enabled)
      set_spin("sources.windows.polling_interval_ms", windows.polling_interval_ms)

      status = ServiceStatus::Settings.from_section(@draft.source(ServiceStatus::SOURCE_ID))
      set_check("sources.service_status.enabled", status.enabled)
      set_spin("sources.service_status.polling_interval_s", status.polling_interval_s)
      set_choice(
        "sources.service_status.feed_environment",
        ServiceStatus::Settings::FEED_ENVIRONMENTS,
        status.feed_environment,
      )
      ServiceStatus::KNOWN_SERVICES.each_key do |id|
        set_check("sources.service_status.services.#{id}", status.service_enabled?(id))
      end

      health = SystemHealth::Settings.from_section(@draft.source(SystemHealth::SOURCE_ID))
      set_check(HEALTH_ENABLED_KEY, health.enabled)
      set_check(HEALTH_ENABLED_MIRROR_KEY, health.enabled)
      set_spin("sources.system_health.polling_interval_s", health.polling_interval_s)
      SystemHealth::RULES.each do |definition|
        key = "health.#{definition.id}"
        form = SystemHealth::AlertForm.from(definition, health.alerts[definition.id]?)
        set_check("#{key}.enabled", form.enabled?)
        set_text("#{key}.threshold", form.threshold)
        set_text("#{key}.clear_threshold", form.clear_threshold)
        set_text("#{key}.secondary_threshold", form.secondary_threshold)
        set_spin("#{key}.for_s", form.for_s)
        set_spin("#{key}.cooldown_s", form.cooldown_s)
        set_check("#{key}.notify_clear", form.notify_clear?)
      end

      xsoverlay = XSOverlay::Settings.from_section(@draft.sink(XSOverlay::SINK_ID))
      set_check("sinks.xsoverlay.enabled", xsoverlay.enabled)
      set_choice("sinks.xsoverlay.transport", TRANSPORTS, xsoverlay.transport.to_s.downcase)
      set_spin("sinks.xsoverlay.websocket_port", xsoverlay.websocket_port)
      set_spin("sinks.xsoverlay.udp_port", xsoverlay.udp_port)
      set_choice("sinks.xsoverlay.destination", DESTINATIONS, xsoverlay.destination.to_s.downcase)
      set_text("sinks.xsoverlay.host", xsoverlay.host)
      set_text("sinks.xsoverlay.frame_host", xsoverlay.frame_host)
      set_spin("sinks.xsoverlay.frame_relay_port", xsoverlay.frame_relay_port)
      set_text("sinks.xsoverlay.frame_token", xsoverlay.frame_token)

      defaults = @draft.defaults
      set_choice("defaults.timeout_mode", TIMEOUT_MODES, defaults.timeout_mode.to_s.downcase)
      set_text("defaults.timeout", defaults.timeout.to_s)
      set_text("defaults.dynamic_timeout.base", defaults.dynamic_timeout.base.to_s)
      set_text("defaults.dynamic_timeout.reading_speed", defaults.dynamic_timeout.reading_speed.to_s)
      set_text("defaults.dynamic_timeout.min", defaults.dynamic_timeout.min.to_s)
      set_text("defaults.dynamic_timeout.max", defaults.dynamic_timeout.max.to_s)
      set_choice(
        "defaults.dynamic_preset",
        DYNAMIC_PRESETS,
        defaults.dynamic_timeout.preset_name || DYNAMIC_PRESET_CUSTOM,
      )
      set_spin("defaults.max_body_length", defaults.max_body_length)
      set_text("defaults.title_template", defaults.title_template)
      set_text("defaults.icon", defaults.icon)
      set_slider("defaults.opacity", defaults.opacity)
      set_slider("defaults.volume", defaults.volume)
      set_text("defaults.sound", defaults.sound)
      update_timeout_inputs

      set_choice("filter.mode", FILTER_MODES, @draft.filter.mode.to_s.downcase)
      @filter_apps.try { |control| control.text = @draft.filter.apps.join("\n") }

      reload_rule_list
      load_rule_form
      reload_observed_apps
    end

    # 一覧を今の @rules に合わせ、選択を戻す。
    #
    # テーブルは行の増減を通知で受け取る。行数が変わらなければ全行の変更として、
    # 変わっていれば旧の行数ぶんの削除と新の行数ぶんの挿入として伝える。
    # 選択の切り替えの途中でも呼ばれるため、そこでは行の増減を伴わない形に収める。
    private def reload_rule_list : Nil
      model = @rule_model
      return unless model

      @suppress_rule_selection = true
      if @rule_rows_notified == @rules.size
        @rules.size.times { |index| model.row_changed(index) }
      else
        (@rule_rows_notified - 1).downto(0) { |index| model.row_deleted(index) }
        @rules.size.times { |index| model.row_inserted(index) }
        @rule_rows_notified = @rules.size
      end
      apply_rule_selection
      @suppress_rule_selection = false
    end

    private def restore_rule_selection : Nil
      @suppress_rule_selection = true
      apply_rule_selection
      @suppress_rule_selection = false
    end

    # 今の @selected_rule をテーブルの選択へ写す。範囲の外なら選択を消す。
    private def apply_rule_selection : Nil
      table = @rule_table
      return unless table

      rows = @selected_rule >= 0 && @selected_rule < @rules.size ? [@selected_rule] : [] of Int32
      table.selection = UIng::Table::Selection.new(rows)
    end

    # 画面の入力をルールへ書き戻す。読めない入力があれば知らせて false を返す。
    private def flush_rule_form_or_warn : Bool
      errors = [] of String
      flush_rule_form(errors)
      return true if errors.empty?

      @window.try(&.msg_box_error(I18n.t("settings.rules.fix_input"), errors.join("\n")))
      false
    end

    private def reload_observed_apps : Nil
      observed = @observed
      return unless observed

      observed.clear
      # 表示した時点の並びを覚えておく。
      # 選ぶまでの間に新しいアプリを観測すると並びが変わり、
      # 選択位置から引き直すと画面で選んだものと違う app_id になるためである。
      @observed_app_ids = @relay.observed_apps.keys.sort
      @observed_app_ids.each do |app_id|
        observed.append("#{app_id} (#{@relay.observed_apps[app_id]?})")
      end
    end

    private def load_rule_form : Nil
      rule = current_rule
      set_text("rule.match_app_id", rule.try(&.match_app_id) || "")

      RULE_OVERRIDE_ROWS.each do |field|
        value = rule ? rule_field(rule, field) : nil
        set_check("rule.override.#{field}", !value.nil?)
        set_text("rule.#{field}", value || "")
        update_rule_field_state(field)
      end
    end

    # 画面の入力をルールへ書き戻す。選択の切り替えと保存の直前に呼ぶ。
    # errors を渡すと、数値として読めない入力をそこへ記録する。
    private def flush_rule_form(errors : Array(String)? = nil) : Nil
      rule = current_rule
      return unless rule

      rule.match_app_id = trimmed("rule.match_app_id")
      RULE_FIELDS.each do |field|
        # 数値と timeout_mode は前後の空白を落として読む。
        # 文字列として保存する項目は入力のまま扱う。
        raw = TRIMMED_RULE_FIELDS.includes?(field) ? trimmed("rule.#{field}") : text("rule.#{field}")
        value = checked?("rule.override.#{field}") ? raw : nil
        assign_rule_field(rule, field, value, errors)
      end
      assign_dynamic_timeout(rule, errors)
    end

    # 上書きした係数だけをルールへ持たせる。
    # 上書きしていない係数は値を持たせず、ルールの解決時に既定の通知設定から埋まる。
    private def assign_dynamic_timeout(rule : ::Config::Rule, errors : Array(String)?) : Nil
      override = ::Config::DynamicTimeoutOverride.new(
        base: dynamic_timeout_value("base", errors),
        reading_speed: dynamic_timeout_value("reading_speed", errors),
        min: dynamic_timeout_value("min", errors),
        max: dynamic_timeout_value("max", errors),
      )
      rule.dynamic_timeout = override.empty? ? nil : override
    end

    private def dynamic_timeout_value(field : String, errors : Array(String)?) : Float64?
      return nil unless checked?("rule.override.dynamic_timeout.#{field}")
      rule_float(trimmed("rule.dynamic_timeout.#{field}"), "dynamic_timeout.#{field}", errors)
    end

    private def current_rule : ::Config::Rule?
      return nil if @selected_rule < 0 || @selected_rule >= @rules.size
      @rules[@selected_rule]
    end

    private def rule_field(rule : ::Config::Rule, field : String) : String?
      case field
      when "timeout_mode"    then rule.timeout_mode.try(&.to_s.downcase)
      when "timeout"         then rule.timeout.try(&.to_s)
      when "max_body_length" then rule.max_body_length.try(&.to_s)
      when "title_template"  then rule.title_template
      when "icon"            then rule.icon
      when "opacity"         then rule.opacity.try(&.to_s)
      when "volume"          then rule.volume.try(&.to_s)
      when "sound"           then rule.sound
      when .starts_with?("dynamic_timeout.")
        rule.dynamic_timeout.try do |dynamic|
          case field.lchop("dynamic_timeout.")
          when "base"          then dynamic.base.try(&.to_s)
          when "reading_speed" then dynamic.reading_speed.try(&.to_s)
          when "min"           then dynamic.min.try(&.to_s)
          when "max"           then dynamic.max.try(&.to_s)
          end
        end
      else nil
      end
    end

    # 入力欄の文字列をルールへ書き戻す。
    #
    # 数値として読めない入力を「上書きなし」として捨てるわけにはいかない。
    # 捨てると既定値を継承した有効な設定になり、検証を通って保存され、
    # 利用者が書いた値が黙って消えるためである。
    # 読めない入力は errors に残し、保存もテスト通知も行わない。
    private def assign_rule_field(
      rule : ::Config::Rule,
      field : String,
      value : String?,
      errors : Array(String)?,
    ) : Nil
      case field
      when "timeout_mode"
        rule.timeout_mode = value.try do |raw|
          mode = ::Config::TimeoutMode.parse?(raw)
          errors << "ルールの timeout_mode は #{TIMEOUT_MODES.join(" / ")} のいずれかで指定する" if mode.nil? && errors
          mode
        end
      when "timeout"
        rule.timeout = rule_float(value, "timeout", errors)
      when "max_body_length"
        rule.max_body_length = rule_integer(value, "max_body_length", errors)
      when "title_template"
        rule.title_template = value
      when "icon"
        rule.icon = value
      when "opacity"
        rule.opacity = rule_float(value, "opacity", errors)
      when "volume"
        rule.volume = rule_float(value, "volume", errors)
      when "sound"
        rule.sound = value
      end
    end

    # NaN と無限大も受け付けない。
    # ルールは検証の前に JSON へ写して複製するため、ここを通すと
    # 検証エラーのダイアログへ辿り着く前に書き出しで例外になる。
    private def rule_float(value : String?, field : String, errors : Array(String)?) : Float64?
      value.try do |raw|
        parsed = raw.to_f64?
        if parsed.nil? || !parsed.finite?
          errors << "ルールの #{field} には有限の数値を入れる: #{raw}" if errors
          next nil
        end
        parsed
      end
    end

    private def rule_integer(value : String?, field : String, errors : Array(String)?) : Int32?
      value.try do |raw|
        parsed = raw.to_i32?
        errors << "ルールの #{field} に整数以外が入っている: #{raw}" if parsed.nil? && errors
        parsed
      end
    end

    private def update_rule_field_state(field : String) : Nil
      control = @controls["rule.#{field}"]?
      return unless control
      checked?("rule.override.#{field}") ? control.enable : control.disable
    end

    # timeout_mode に応じて、使わないほうの入力欄を触れなくする。
    # dynamic の係数は、簡単設定でカスタムを選んだときだけ編集できる（issue #45）。
    private def update_timeout_inputs : Nil
      dynamic = selected_value("defaults.timeout_mode", TIMEOUT_MODES) == "dynamic"
      custom = selected_value("defaults.dynamic_preset", DYNAMIC_PRESETS) == DYNAMIC_PRESET_CUSTOM
      DYNAMIC_TIMEOUT_FIELDS.each do |field|
        control = @controls["defaults.dynamic_timeout.#{field}"]
        dynamic && custom ? control.enable : control.disable
      end
      dynamic ? @combos["defaults.dynamic_preset"].enable : @combos["defaults.dynamic_preset"].disable
      dynamic ? @controls["defaults.timeout"].disable : @controls["defaults.timeout"].enable
    end

    # 簡単設定で選ばれたプリセットの係数を入力欄へ流し込む（issue #45）。
    #
    # 設定ファイルへ書くのは係数の実値であり、プリセットの名前は残らない。
    # 画面が持つのは入力欄へ値を入れるところまでで、保存も検証も今までの経路をそのまま通る。
    #
    # カスタムでは何も書き込まない。
    # 直前に選んでいたプリセットの係数がそのまま残り、直したいところだけ直せる。
    private def apply_dynamic_preset : Nil
      preset = ::Config::DynamicTimeout.preset(selected_value("defaults.dynamic_preset", DYNAMIC_PRESETS))
      preset.try do |values|
        set_text("defaults.dynamic_timeout.base", values.base.to_s)
        set_text("defaults.dynamic_timeout.reading_speed", values.reading_speed.to_s)
        set_text("defaults.dynamic_timeout.min", values.min.to_s)
        set_text("defaults.dynamic_timeout.max", values.max.to_s)
      end
      update_timeout_inputs
    end

    # ルールの追加と削除と並べ替えは入力欄を通らないため、
    # 変更ハンドラが動かない。編集した印はここで自分で付ける。
    private def add_rule : Nil
      return unless flush_rule_form_or_warn
      @rules << ::Config::Rule.new("")
      @selected_rule = @rules.size - 1
      mark_dirty
      reload_rule_list
      load_rule_form
    end

    private def remove_rule : Nil
      return if @selected_rule < 0 || @selected_rule >= @rules.size
      @rules.delete_at(@selected_rule)
      @selected_rule = @rules.empty? ? -1 : Math.min(@selected_rule, @rules.size - 1)
      mark_dirty
      reload_rule_list
      load_rule_form
    end

    # 先勝ちマッチのため、並び順そのものが設定の意味を持つ。
    private def move_rule(offset : Int32) : Nil
      return unless flush_rule_form_or_warn
      target = @selected_rule + offset
      return if @selected_rule < 0 || target < 0 || target >= @rules.size

      @rules.swap(@selected_rule, target)
      @selected_rule = target
      mark_dirty
      reload_rule_list
      load_rule_form
    end

    private def apply_observed_app : Nil
      index = @observed.try(&.selected) || -1
      return if index < 0

      app_id = @observed_app_ids[index]?
      return unless app_id
      set_text("rule.match_app_id", app_id)
      # 入力欄への代入では変更ハンドラが動かない。
      mark_dirty
    end

    private def open_update_page : Nil
      url = @update_url.call
      return unless url
      open_url(url)
    end

    private def open_repository : Nil
      open_url(REPOSITORY_URL)
    end

    private def open_url(url : String) : Nil
      {% if flag?(:windows) %}
        Win32.open_with_shell(url)
      {% end %}
    end

    # 主ループから毎周期呼ぶ。表示中だけ、一定間隔で状態のラベルを映し直す。
    #
    # 利用者が Windows の設定画面で通知アクセスを切り替えても、
    # 開いたままの画面には届かない。開いた時点の表示が残り続けることになる。
    def tick(now : Time::Span = Time.monotonic) : Nil
      return unless @window
      return if now < @next_status_refresh

      @next_status_refresh = now + STATUS_REFRESH_INTERVAL
      refresh_status
    end

    private def refresh_status : Nil
      return unless @window
      @access_label.try do |label|
        label.text = I18n.t("settings.sources.access_status", {"status" => @access_status.call})
      end
      @steamvr_label.try do |label|
        label.text = I18n.t("settings.steamvr.status", {"status" => @steamvr_status.call})
      end
      @update_label.try { |label| label.text = @update_status.call }
      @oyasumivr_label.try do |label|
        label.text = I18n.t("settings.sleep.oyasumivr_status", {"status" => @oyasumivr_status.call})
      end
      @health_label.try do |label|
        label.text = I18n.t("settings.health.status", {"status" => @system_health_status.call})
      end
      statuses = @system_health_rules.call
      @health_summary_label.try { |label| label.text = health_summary_text(statuses) }
      statuses.each do |status|
        @health_state_labels[status.rule.id]?.try { |label| label.text = health_state_text(status) }
        @health_value_labels[status.rule.id]?.try { |label| label.text = health_value_text(status) }
      end
      connected = @steamvr_connected.call
      {@steamvr_register_button, @steamvr_unregister_button}.each do |control|
        control.try { |target| connected ? target.enable : target.disable }
      end
      @update_button.try do |control|
        @update_url.call.nil? ? control.disable : control.enable
      end
      @update_action_button.try do |control|
        label, enabled = @update_action.call
        control.text = label
        enabled ? control.enable : control.disable
      end
    end

    # 画面の入力から設定スナップショットを組み立てる。
    # 数値として読めない入力はここで拾い、保存も反映も行わない。
    private def collect : {::Config::Root?, Array(String)}
      errors = [] of String
      flush_rule_form(errors)

      root = @draft.dup_snapshot
      root.log_level = selected_value("log_level", LOG_LEVELS)
      root.language = selected_value("language", LANGUAGES)
      root.update.channel = selected_value("update_channel", UPDATE_CHANNELS)
      root.update.check_enabled = checked?("update.check_enabled")
      root.dashboard.enabled = checked?("dashboard.enabled")
      # 知らせ済みの版はアプリが書き込む記録であり、画面では編集しない。
      # 画面を開いている間に更新の確認が終わると現在の設定だけが変わるため、
      # steamvr セクションと同じく、下書きの古い記録で上書きしない。
      root.update.notified_version = @config.current.update.notified_version
      root.sleep.schedule.enabled = checked?("sleep.schedule.enabled")
      root.sleep.schedule.start_time = trimmed("sleep.schedule.start")
      root.sleep.schedule.end_time = trimmed("sleep.schedule.end")
      root.sleep.manual_duration_h = spin_value("sleep.manual_duration_h")
      root.sleep.oyasumivr.enabled = checked?("sleep.oyasumivr.enabled")
      root.sleep.oyasumivr.poll_interval_s = spin_value("sleep.oyasumivr.poll_interval_s")

      root.sources = root.sources.dup
      root.sources[WinNotification::SOURCE_ID] = JSON.parse({
        "enabled"             => checked?("sources.windows.enabled"),
        "polling_interval_ms" => spin_value("sources.windows.polling_interval_ms"),
      }.to_json)
      # feed_url は下書きのものを引き継ぎ、取得先の切り替えが画面に出ているときだけ選択で置き換える。
      # 画面に出ていない項目を既定値で上書きすると、設定ファイルで向け直した取得先が保存で戻る。
      status = ServiceStatus::Settings.from_section(@draft.source(ServiceStatus::SOURCE_ID))
      if @radios.has_key?("sources.service_status.feed_environment")
        status.select_feed_environment(
          selected_value("sources.service_status.feed_environment", ServiceStatus::Settings::FEED_ENVIRONMENTS)
        )
      end
      status.enabled = checked?("sources.service_status.enabled")
      status.polling_interval_s = spin_value("sources.service_status.polling_interval_s")
      # 画面に並べていない id は捨てる。配信に無いサービスの有効を残しても意味が無い。
      status.services = ServiceStatus::KNOWN_SERVICES.keys.to_h do |id|
        {id, checked?("sources.service_status.services.#{id}")}
      end
      root.sources[ServiceStatus::SOURCE_ID] = JSON.parse(status.to_json)

      collect_health(root, errors)

      root.sinks = root.sinks.dup
      root.sinks[XSOverlay::SINK_ID] = JSON.parse({
        "enabled"          => checked?("sinks.xsoverlay.enabled"),
        "transport"        => selected_value("sinks.xsoverlay.transport", TRANSPORTS),
        "websocket_port"   => spin_value("sinks.xsoverlay.websocket_port"),
        "udp_port"         => spin_value("sinks.xsoverlay.udp_port"),
        "destination"      => selected_value("sinks.xsoverlay.destination", DESTINATIONS),
        "host"             => trimmed("sinks.xsoverlay.host"),
        "frame_host"       => trimmed("sinks.xsoverlay.frame_host"),
        "frame_relay_port" => spin_value("sinks.xsoverlay.frame_relay_port"),
        "frame_token"      => trimmed("sinks.xsoverlay.frame_token"),
      }.to_json)

      defaults = root.defaults
      defaults.timeout_mode = ::Config::TimeoutMode.parse(selected_value("defaults.timeout_mode", TIMEOUT_MODES))
      defaults.timeout = number("defaults.timeout", "固定の表示時間", errors)
      defaults.dynamic_timeout = ::Config::DynamicTimeout.new(
        base: number("defaults.dynamic_timeout.base", "dynamic の基準", errors),
        reading_speed: number("defaults.dynamic_timeout.reading_speed", "dynamic の読字速度", errors),
        min: number("defaults.dynamic_timeout.min", "dynamic の下限", errors),
        max: number("defaults.dynamic_timeout.max", "dynamic の上限", errors),
      )
      defaults.max_body_length = spin_value("defaults.max_body_length")
      defaults.title_template = text("defaults.title_template")
      defaults.icon = text("defaults.icon")
      defaults.opacity = slider_value("defaults.opacity")
      defaults.volume = slider_value("defaults.volume")
      defaults.sound = text("defaults.sound")

      root.filter.mode = ::Config::FilterMode.parse(selected_value("filter.mode", FILTER_MODES))
      root.filter.apps = (@filter_apps.try(&.text) || "").lines.map(&.strip).reject(&.empty?)
      root.rules = @rules.map { |rule| ::Config::Rule.from_json(rule.to_json) }

      # steamvr セクションはアプリが書き込む記録であり、画面では編集しない。
      # SteamVR タブのボタンで登録や解除を行うと現在の設定だけが変わるため、
      # 下書きの古い記録で上書きしないよう、保存の直前に最新のものへ差し替える。
      root.steamvr = ::Config::SteamVRSection.from_json(@config.current.steamvr.to_json)

      return {nil, errors} unless errors.empty?
      {root, errors}
    end

    # システムヘルスのセクションを、画面の入力から組み立てる。
    #
    # 画面に無い項目（取得元の有効と無効、知らない規則）は下書きのものを引き継ぐ。
    #
    # 入力が下書きと同じ内容なら、セクションには触らない。
    # 設定ファイルの 95 は読み直すと 95.0 になり、項目の並びも変わる。
    # 書き戻すと、何も編集していないのに未保存の変更があると見なされる。
    private def collect_health(root : ::Config::Root, errors : Array(String)) : Nil
      section = @draft.source(SystemHealth::SOURCE_ID)
      before = SystemHealth::Settings.from_section(section).to_json
      health = SystemHealth::Settings.from_section(section)
      health.enabled = checked?(HEALTH_ENABLED_KEY)
      health.polling_interval_s = spin_value("sources.system_health.polling_interval_s")
      SystemHealth::RULES.each do |definition|
        key = "health.#{definition.id}"
        form = SystemHealth::AlertForm.new(
          enabled: checked?("#{key}.enabled"),
          threshold: text("#{key}.threshold"),
          clear_threshold: text("#{key}.clear_threshold"),
          secondary_threshold: text("#{key}.secondary_threshold"),
          for_s: spin_value("#{key}.for_s"),
          cooldown_s: spin_value("#{key}.cooldown_s"),
          notify_clear: checked?("#{key}.notify_clear"),
        )
        previous = health.alerts[definition.id]?
        alert = form.to_settings(definition, previous, health_rule_label(definition.id), errors)
        # 設定に無かった規則を既定値のまま書き足すことはしない。
        health.alerts[definition.id] = alert unless previous.nil? && alert.empty?
      end
      return if health.to_json == before

      root.sources[SystemHealth::SOURCE_ID] = JSON.parse(health.to_json)
    end

    private def save(window : UIng::Window) : Nil
      root, parse_errors = collect
      unless root
        window.msg_box_error(I18n.t("settings.dialog.cannot_save"), parse_errors.join("\n"))
        return
      end

      # 画面で全項目を確かめたうえでの保存なので、読めなかったファイルもここで置き換える。
      errors = @config.save(root, overwrite_unreadable: true)
      if errors.empty?
        @draft = @config.current.dup_snapshot
        # 保存の直前に書き戻した match_app_id を一覧の見出しへ反映する。
        reload_rule_list
        @close_warned = false
        @dirty = false
        @external_change_label.try { |label| label.text = "" }
        window.msg_box(I18n.t("settings.dialog.saved"), I18n.t("settings.dialog.saved_body"))
      else
        window.msg_box_error(I18n.t("settings.dialog.cannot_save"), errors.map(&.to_s).join("\n"))
      end
    end

    # テスト通知は保存せず、編集中の既定の通知設定をそのまま使って送る。
    # テスト通知でも保存と同じ検証を通す。
    # 範囲外や有限でない値をそのまま送ると、何も出ないか、シンクが解釈できない通知になる。
    private def send_test(window : UIng::Window) : Nil
      root, parse_errors = collect
      unless root
        window.msg_box_error(I18n.t("settings.dialog.cannot_send_test"), parse_errors.join("\n"))
        return
      end

      errors = @config.validate(root)
      unless errors.empty?
        window.msg_box_error(I18n.t("settings.dialog.cannot_send_test"), errors.map(&.to_s).join("\n"))
        return
      end

      @relay.send_test(
        root.defaults.to_resolved,
        I18n.t("notify.test.title"),
        I18n.t("notify.test.body"),
      )
    end

    # 未保存の変更があるまま閉じようとしたときは、一度警告を出して操作をやり直させる。
    # libui-ng が持つのは確認のないメッセージ表示だけなので、
    # 「保存するか破棄するか」の選択は、警告のあとにもう一度閉じる操作をするかで表す。
    # 未保存の編集があれば知らせて真を返す。
    #
    # 更新の適用のように、その場でアプリが終わる操作の前に呼ぶ。
    # 閉じるときは警告しているのに、再起動だけ黙って下書きを捨てるわけにはいかない。
    # 一度きりの警告にはしない。閉じる操作と違い、押し直しの意思表示が要る場面ではなく、
    # 保存するか閉じるかを先に決めてもらう。
    def warn_if_unsaved? : Bool
      window = @window
      return false unless window

      root, _ = collect
      return false unless root.nil? || root.to_json != @config.current.to_json

      window.msg_box(I18n.t("settings.dialog.unsaved"), I18n.t("settings.dialog.update_unsaved_body"))
      true
    end

    private def request_close(window : UIng::Window) : Nil
      root, _ = collect
      changed = root.nil? || root.to_json != @config.current.to_json

      if changed && !@close_warned
        @close_warned = true
        window.msg_box(I18n.t("settings.dialog.unsaved"), I18n.t("settings.dialog.unsaved_body"))
        return
      end

      # 破棄した内容をそのままにすると、次に開いたときに再び現れて保存できてしまう。
      # ウィンドウは作り直さず再表示するだけなので、ここで下書きと入力欄を戻す。
      if changed
        reset_draft
      else
        # 編集を元に戻した結果、保存済みの内容と一致した場合である。
        # 捨てるものは無いが、編集した印は消しておく。
        # 印が残ったままだと、次に開いたときに設定ファイルの変更を読み直さない。
        @dirty = false
      end
      @close_warned = false
      window.hide
    end

    # 以降は控えめな見た目の入力欄を作るための小道具である。

    private def entry(key : String) : UIng::Entry
      control = UIng::Entry.new
      control.on_changed { |_text| mark_dirty }
      @controls[key] = control
      control
    end

    # 入力欄ごとの追加処理は on_change で受け取る。
    # libui-ng が覚えるハンドラは入力欄ごとに 1 つだけなので、
    # 呼び出し側で登録し直すと mark_dirty が消える。
    private def check(key : String, label : String, on_change : Proc(Nil)? = nil) : UIng::Checkbox
      control = UIng::Checkbox.new(label)
      control.on_toggled do |_checked|
        mark_dirty
        on_change.try(&.call)
      end
      @checks[key] = control
      control
    end

    private def combo(key : String, items : Array(String), on_change : Proc(Nil)? = nil) : UIng::Combobox
      control = UIng::Combobox.new
      items.each { |item| control.append(item) }
      control.selected = 0
      control.on_selected do |_index|
        mark_dirty
        on_change.try(&.call)
      end
      @combos[key] = control
      control
    end

    # 2 択はラジオボタンで出す（issue #36）。
    # ドロップダウンは開くまで他の選択肢が見えない。2 つなら常に並べて見せられる。
    # 表示は翻訳した文字列を使い、保存値は設定ファイルの英語トークンのまま変えない。
    private def radio(key : String, labels : Array(String), on_change : Proc(Nil)? = nil) : UIng::RadioButtons
      control = UIng::RadioButtons.new(labels)
      control.selected = 0
      control.on_selected do |_index|
        mark_dirty
        on_change.try(&.call)
      end
      @radios[key] = control
      control
    end

    # 選択肢の表示文字列。並びはトークンの配列と揃える。
    private def choices(group : String, items : Array(String)) : Array(String)
      items.map { |item| I18n.t("settings.choice.#{group}.#{item}") }
    end

    # スライダの目盛り。設定の 0.0〜1.0 を 0.01 刻みで扱う。
    # 手で書いたこれより細かい値は、この画面から保存すると 0.01 へ丸まる。
    SLIDER_SCALE = 100

    # 0.0〜1.0 の割合はスライダで編集する（issue #36）。
    # 入力欄では範囲が画面から読めず、範囲外は保存時の検証で初めて分かる。
    # 隣に今の値を出す。表記は設定ファイルやルールの上書き欄と同じ 0.0〜1.0 とし、
    # ここだけ % にして 2 つの表記を混ぜない。
    private def slider_row(key : String) : UIng::Box
      row = UIng::Box.new(:horizontal, padded: true)
      control = UIng::Slider.new(0, SLIDER_SCALE)
      value_label = UIng::Label.new(format_ratio(0))
      control.on_changed do |value|
        value_label.text = format_ratio(value)
        mark_dirty
      end
      @sliders[key] = control
      @slider_labels[key] = value_label
      row.append(control, true)
      row.append(value_label, false)
      row
    end

    private def format_ratio(scaled : Int32) : String
      sprintf("%.2f", scaled.to_f / SLIDER_SCALE)
    end

    private def slider_value(key : String) : Float64
      (@sliders[key]?.try(&.value) || 0).to_f / SLIDER_SCALE
    end

    # 値の代入では on_changed が動かないため、隣のラベルもここで書き直す。
    private def set_slider(key : String, value : Float64) : Nil
      scaled = (value * SLIDER_SCALE).round.to_i.clamp(0, SLIDER_SCALE)
      @sliders[key]?.try { |control| control.value = scaled }
      @slider_labels[key]?.try { |label| label.text = format_ratio(scaled) }
    end

    # 上書き行の見出し。辞書に無い行はフィールド名のまま出す。
    private def rule_row_label(field : String) : String
      key = RULE_FIELD_LABEL_KEYS[field]?
      key ? I18n.t(key) : field
    end

    private def spin(key : String, min : Int32, max : Int32) : UIng::Spinbox
      control = UIng::Spinbox.new(min, max)
      control.on_changed { |_value| mark_dirty }
      @spins[key] = control
      control
    end

    private def button(label : String, &block : -> Nil) : UIng::Button
      control = UIng::Button.new(label)
      control.on_clicked { block.call }
      control
    end

    # 入力された文字列をそのまま返す。
    # title_template や icon や sound には前後の空白を含む値もありうるため、
    # 一律で落とすと利用者が設定した値を黙って書き換えることになる。
    # 編集された印を付ける。閉じる確認もやり直す。
    private def mark_dirty : Nil
      @dirty = true
      @close_warned = false
    end

    private def text(key : String) : String
      @controls[key]?.try(&.text) || ""
    end

    # 前後の空白を落として返す。数値欄や app_id のように、空白に意味が無い項目で使う。
    private def trimmed(key : String) : String
      text(key).strip
    end

    private def set_text(key : String, value : String) : Nil
      @controls[key]?.try { |control| control.text = value }
    end

    private def checked?(key : String) : Bool
      @checks[key]?.try(&.checked?) || false
    end

    private def set_check(key : String, value : Bool) : Nil
      @checks[key]?.try { |control| control.checked = value }
    end

    # 同じキーの選択部品（ラジオかドロップダウン）から、選ばれたトークンを返す。
    private def selected_value(key : String, items : Array(String)) : String
      index = @radios[key]?.try(&.selected) || @combos[key]?.try(&.selected) || 0
      # 負の添字で配列の後ろへ回り込ませない。未選択は先頭として扱う。
      return items.first if index < 0

      items[index]? || items.first
    end

    private def set_choice(key : String, items : Array(String), value : String) : Nil
      index = items.index(value) || 0
      @radios[key]?.try { |control| control.selected = index }
      @combos[key]?.try { |control| control.selected = index }
    end

    private def spin_value(key : String) : Int32
      @spins[key]?.try(&.value) || 0
    end

    private def set_spin(key : String, value : Int32) : Nil
      @spins[key]?.try { |control| control.value = value }
    end

    private def number(key : String, label : String, errors : Array(String)) : Float64
      raw = trimmed(key)
      value = raw.to_f64?
      return value if value && value.finite?
      errors << "#{label} には有限の数値を入れる: #{raw}"
      0.0
    end
  end
end
