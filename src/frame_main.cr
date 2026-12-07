require "log"
require "socket"

require "./frame/cli"
require "./frame/config"
require "./frame/dashboard_settings"
require "./frame/desktop_entry"
require "./frame/locale"
require "./frame/paths"
require "./frame/relay_host"
require "./frame/standby"
require "./frame/systemd"
require "./frame/update_monitor"
require "./frame/updater"
require "./dashboard/cairo"
require "./dashboard/frame_presenter"
require "./dashboard/openvr_overlay"
require "./dashboard/usecase"
require "./frame_relay/discovery"
require "./frame_relay/models"
require "./frame_relay/server"
require "./desktop_notification/repository"
require "./desktop_notification/usecase"
require "./frame_sources/sources"
require "./notify/usecase"
require "./runtime/ca_bundle"
require "./runtime/i18n"
require "./runtime/icon_repository"
require "./runtime/logging"
require "./service_status/repository"
require "./service_status/usecase"
require "./sleep/usecase"
require "./update/repository"
require "./xsoverlay/models"
require "./xsoverlay/websocket_repository"

# Frame 版の composition root。
#
# Steam Frame（aarch64 の SteamOS）の中で常駐し、Frame の中で出た通知と、PC 版から受けた通知を Frame の XSOverlay へ渡す。
# Windows 版（main.cr）とは実行ファイルを分けてある。トレイと設定ウィンドウ、WinRT のシムは Frame に対応物が無い。
# 通知の流れ（フィルタ、アプリ別ルール、整形、履歴）、睡眠時の停止、XSOverlay への送信、更新の確認は Windows 版と同じものを使う。
module KxNotifyUtilsFrame
  # リリースのワークフローが、タグから決めた値を KXNOTIFYUTILS_VERSION で渡す。
  # 手元のビルドでは渡らないため、リリース版と見分けが付く既定値を使う。
  VERSION = {{ (env("KXNOTIFYUTILS_VERSION") || "") == "" ? "0.1.0-dev" : env("KXNOTIFYUTILS_VERSION") }}

  Log = ::Log.for("main")

  def self.t(key : String, vars : Hash(String, String) = {} of String => String) : String
    Runtime::I18n.t(key, vars)
  end

  # 表示の言語を決める。設定が auto なら Steam の表示言語に従い、分からなければ環境変数から決める（Frame::Locale）。
  def self.resolve_locale(env = ENV, language : String = "auto") : String
    steam_language = language.in?("ja", "en") ? nil : Frame::Locale.read_steam_language(Frame::Locale.steam_registry_path(env))
    Frame::Locale.resolve(language, env, steam_language)
  end

  # Frame の XSOverlay へつなぐシンクを作る。Frame の中なので、相手は常に自分自身である。
  def self.upstream(config : Frame::Config) : XSOverlay::WebsocketRepository
    settings = XSOverlay::Settings.new
    settings.host = "127.0.0.1"
    settings.websocket_port = config.xsoverlay.websocket_port
    XSOverlay::WebsocketRepository.new(settings)
  end

  # 常駐。
  #
  # 通知の流れは Windows 版と同じ中継（Notify::RelayUsecase）を通す。
  # 通知元が返した通知を、フィルタ、アプリ別ルール、整形の順に処理して、Frame の中の XSOverlay へ送る。
  # PC 版から届いた通知だけは別で、PC 版が整形を済ませているので、中継のサーバがそのまま XSOverlay へ渡す。
  class Resident
    def initialize
      @stop = Channel(Nil).new(1)
    end

    # 主ループの 1 拍の長さ。通知元とダッシュボードを見に行く間隔の下限になる。
    TICK = 250.milliseconds

    def run : Int32
      config = Frame::Config.load(Frame::Paths.config_path)
      setup_logging(config.log_level)
      Log.info { "KxNotifyUtils（Frame 版）#{VERSION} を起動した" }
      Runtime::CaBundle.chosen.try { |path| Log.info { "認証局の証明書を #{path} から読む（SSL_CERT_FILE）" } }

      if config.relay.enabled && config.relay.token.empty?
        # トークンが無いまま受け付けると、同じ LAN のどの機器からでも通知を出せてしまう。
        Log.error { "共有トークンが設定されていない。`#{Frame::Paths::EXECUTABLE_NAME} install` を実行する必要がある" }
        STDERR.puts KxNotifyUtilsFrame.t("frame.run.no_token")
        return 1
      end

      write_desktop_entry
      upstream = KxNotifyUtilsFrame.upstream(config)
      recent = Dashboard::Recent.new
      # 通知元は、ダッシュボードから設定を変えると作り直す。
      # 以下の Proc は parts を通して見るので、作り直したあとのものを見る。
      parts = Parts.new(config)

      # 中継のポートを取れなくても常駐は続ける。Frame の中の通知とダッシュボードは、中継が無くても働く。
      # 取れなかったポートは、主ループの中で取り直す。
      relay_host = Frame::RelayHost.new(upstream, VERSION, ->(text : String) do
        FrameRelay::Filter.notification(text).try do |(title, body)|
          recent.add(title, Dashboard::RecentEntry::Origin::Pc, body: body)
        end
        nil
      end)
      if config.relay.enabled
        relay_host.start(config.relay)
      else
        Log.info { "PC 版からの中継は無効になっている（relay.enabled）。Frame 版の通知元だけで動く" }
      end

      translate = ->(key : String, vars : Hash(String, String)) { KxNotifyUtilsFrame.t(key, vars) }
      pc_connected = -> { relay_host.client_count > 0 }
      icons = Runtime::IconRepository.new
      root = config.to_root
      sleep_gate = Sleep::Usecase.new(root.sleep)
      battery = FrameSources::BatterySource.new(
        FrameSources::SysfsBatteryReader.new, translate,
        config.battery.enabled, config.battery.low_percent, config.battery.critical_percent)
      parts.desktop = build_desktop(config)
      parts.status = build_status(config, pc_connected)
      sources = [parts.desktop, battery, parts.status].compact.map(&.as(Notify::SourceRepository))
      builders = [
        DesktopNotification::MessageBuilder.new(icons),
        FrameSources::BatteryMessageBuilder.new(icons),
        ServiceStatus::MessageBuilder.new(icons),
      ] of Notify::MessageBuilder
      relay = Notify::RelayUsecase.new(sources, [upstream] of Notify::PostRepository, builders, root, sleep_gate)
      core = Core.new(relay, sleep_gate, battery, icons)

      presenter = Dashboard::FramePresenter.new(translate)
      # ダッシュボードで押された操作。画面を描いている途中で作り直さないよう、溜めておいて拍の終わりに行う。
      events = [] of Proc(Nil)
      settings = build_settings(parts, core, translate, upstream, pc_connected, relay_host)
      dashboard = build_dashboard(
        config,
        -> do
          presenter.snapshot(Dashboard::FrameState.new(
            version: VERSION,
            xsoverlay_connected: upstream.connected?,
            notifying: notifying(core),
            relay_enabled: relay_host.enabled?,
            relay_listening: relay_host.listening?,
            relay_port: parts.config.relay.port,
            pc_clients: relay_host.client_count,
            battery: battery.reading.try { |value| Dashboard::BatteryStatus.new(value.percent, value.charging) },
            suppressing: parts.status.try(&.deferring?) || false,
            recent: recent.entries.dup,
          )).copy_with(settings: settings.tabs, settings_bar: settings.bar)
        end,
        ->(key : String, direction : Int32) { events << -> { settings.press(key, direction) }; nil },
        ->(key : String, text : String) { events << -> { settings.input(key, text) }; nil },
      )

      # ダッシュボードのアイコンの「閉じる」で、次に SteamVR が起動するまでタブを休ませる。中継は続ける。
      # 前の常駐が休んでいれば引き継ぐ。
      standby = Frame::Standby.new(Frame::Paths.standby_state_path)
      dashboard.try do |usecase|
        usecase.suspended = -> { standby.check }
        usecase.on_closed = -> { standby.enter }
      end

      upstream.start
      sources.each { |source| guard("通知元 #{source.source_id} の開始") { source.start } }

      trap_signals
      last_history = 0_i64
      until stop_requested?
        guard("中継の待ち受け") { relay_host.tick }
        guard("通知元") { relay.tick }
        guard("直近の通知") { last_history = sync_recent(relay.history, recent, last_history) }
        guard("ダッシュボード") { dashboard.try(&.tick) }
        until events.empty?
          event = events.shift
          guard("設定の変更") { event.call }
        end
      end
      0
    ensure
      dashboard.try(&.stop) rescue nil
      relay.try(&.sources.each { |source| source.stop rescue nil })
      relay_host.try(&.stop)
      upstream.try(&.stop)
      Log.info { "KxNotifyUtils（Frame 版）を終了する" }
    end

    # 設定に合わせて作り直すもの。
    private class Parts
      property config : Frame::Config
      property desktop : DesktopNotification::Repository?
      property status : FrameSources::DeferredSource?

      def initialize(@config : Frame::Config)
      end
    end

    # 起動から終了まで同じものを使い、設定が変わったら中身だけを差し替えるもの。
    private record Core,
      relay : Notify::RelayUsecase,
      sleep : Sleep::Usecase,
      battery : FrameSources::BatterySource,
      icons : Runtime::IconRepository

    # Frame 版の通知元を、いま XSOverlay へ送っているか。
    private def notifying(core : Core) : Dashboard::FrameState::Notifying
      return Dashboard::FrameState::Notifying::Paused if core.relay.paused
      core.sleep.sleeping? ? Dashboard::FrameState::Notifying::Sleeping : Dashboard::FrameState::Notifying::Running
    end

    # 中継が履歴へ足した通知を、ダッシュボードの直近の通知へ写す。どこまで写したかを返す。
    private def sync_recent(history : Notify::History, recent : Dashboard::Recent, last : Int64) : Int64
      fresh = history.entries.select { |entry| entry.id > last }
      fresh.reverse_each do |entry|
        recent.add(
          entry.title, Dashboard::RecentEntry::Origin::Frame, entry.at, entry.app_name, entry.outcome.delivered?, entry.body)
      end
      fresh.first?.try(&.id) || last
    end

    # VR のメニューの「プログラムを起動」に出す .desktop を、無いか古ければ書き出す。
    #
    # `install` も書き出すが、自動更新は `install` を通らずに実行ファイルを置き換えて常駐を起動し直す。
    # .desktop より前の版から上げた環境にも、置き換えた版が起動した時点で入るようにする。
    # `install` を経ずに `run` を直接起動した環境（開発中など）には書かない。
    private def write_desktop_entry : Nil
      return unless Frame::Systemd.installed?
      Frame::DesktopEntry.write(Frame::Paths.executable_path)
    rescue exception : ArgumentError | File::Error
      Log.warn(exception: exception) { ".desktop を書き出せなかった" }
    end

    # ダッシュボードの設定画面を組み立てる。
    private def build_settings(
      parts : Parts, core : Core, translate, upstream, pc_connected : -> Bool, relay_host : Frame::RelayHost,
    ) : Frame::DashboardSettings
      hooks = Frame::DashboardSettings::Hooks.new
      hooks.observed_apps = -> { core.relay.observed_apps }
      hooks.desktop_status = -> do
        desktop = parts.desktop
        key = if desktop.nil?
                "disabled"
              elsif !desktop.connected?
                "disconnected"
              else
                desktop.serving? ? "serving" : "monitoring"
              end
        KxNotifyUtilsFrame.t("dashboard.settings.frame.desktop_status.#{key}")
      end
      hooks.relaying = -> { !core.relay.paused }
      hooks.sleeping = -> { core.sleep.sleeping? }
      hooks.on_toggle_pause = -> do
        core.relay.paused = !core.relay.paused
        Log.info { core.relay.paused ? "通知を一時停止した" : "通知を再開した" }
      end
      hooks.on_toggle_sleep = -> do
        if core.sleep.sleeping?
          core.sleep.stop
          Log.info { "おやすみモードを終えた" }
        else
          ends = core.sleep.start_manual
          Log.info { "おやすみモードを始めた（#{ends.to_s("%H:%M")} まで）" }
        end
      end
      hooks.autostart = -> { Frame::Systemd.installed? ? Frame::Systemd.autostart_enabled?.as(Bool?) : nil.as(Bool?) }
      hooks.on_set_autostart = ->(enabled : Bool) do
        changed = Frame::Systemd.set_autostart(enabled)
        Log.info { "設定画面から自動起動を#{enabled ? "有効" : "無効"}にした" } if changed
        changed
      end
      # 終了コード 0 で終える。ユニットは Restart=on-failure なので、systemd は起動し直さない。
      # systemctl stop を呼ばないのは、ユニットを経ずに `run` を起動した場合にも同じように終えるためである。
      hooks.on_quit = -> do
        Log.info { "設定画面から常駐を終える" }
        request_stop
      end
      monitor = Frame::UpdateMonitor.new(
        ::Update::GitHubRepository.new("KxNotifyUtils/#{VERSION}", ::Update::FRAME_ASSET_NAME),
        VERSION,
        Frame::UpdateStateStore.new(Frame::Paths.update_state_path),
        -> { parts.config.update.channel },
        translate,
        -> { Frame::Systemd.installed? },
        -> { Frame::Systemd.start_manual_update(Frame::Paths.executable_path) },
      )
      hooks.update_lines = -> { monitor.lines }
      hooks.update_checking = -> { monitor.checking? }
      hooks.update_busy = -> { monitor.busy? }
      hooks.update_installed = -> { monitor.installed? }
      hooks.on_update_check = -> { monitor.check }
      hooks.on_update_run = -> { monitor.start }
      hooks.on_send_test = ->(resolved : ::Config::Resolved) do
        core.relay.send_test(
          resolved, KxNotifyUtilsFrame.t("notify.test.title"), KxNotifyUtilsFrame.t("notify.test.body"),
          DesktopNotification::SOURCE_ID)
        nil
      end
      Frame::DashboardSettings.new(
        -> { parts.config },
        translate,
        ->(updated : Frame::Config) { change_config(parts, core, updated, upstream, pc_connected, relay_host) },
        VERSION,
        hooks,
      )
    end

    # ダッシュボードで保存された設定を書き出し、変わった部分だけを作り直す。
    # できなかったときは、画面へ出す理由の文を返す。
    #
    # 書き出すのは、いまの設定ファイルへ、画面で変えた項目だけを載せたものである。
    # 常駐の持っている設定の全体で置き換えると、起動のあとに手で書き換えた項目を失う。
    # 手で書き換えたほかの項目は、ファイルには残るが、起動し直すまで動作には表れない。
    private def change_config(
      parts : Parts, core : Core, updated : Frame::Config, upstream, pc_connected : -> Bool, relay_host : Frame::RelayHost,
    ) : String?
      previous = parts.config
      return nil if updated.to_json == previous.to_json

      # 先に書き出す。読めない、書けないときは動作も変えない。画面と設定ファイルが食い違わないようにする。
      # 読めない設定ファイルは、利用者が直している途中かもしれないので上書きしない。
      begin
        disk = Frame::Config.load(Frame::Paths.config_path)
        merged = Frame::Config.merge(previous, updated, disk)
        unless merged.validate.empty?
          Log.warn { "設定ファイルの内容と合わないため、ダッシュボードからの変更を見送った: #{merged.validate.join(" / ")}" }
          return KxNotifyUtilsFrame.t("dashboard.settings.frame.conflict")
        end
        merged.save(Frame::Paths.config_path)
      rescue exception
        Log.error(exception: exception) { "ダッシュボードから変えた設定を書き出せなかった" }
        return KxNotifyUtilsFrame.t("dashboard.settings.frame.write_failed")
      end
      Log.info { "ダッシュボードから設定を変更した" }
      parts.config = updated

      setup_logging(updated.log_level) if previous.log_level != updated.log_level

      # 送り先のポートを変えたら、XSOverlay へつなぎ直す。
      if previous.xsoverlay.websocket_port != updated.xsoverlay.websocket_port
        upstream.stop
        upstream.settings = KxNotifyUtilsFrame.upstream(updated).settings
        upstream.start
      end

      # 中継を始め直すと、つながっている PC 版は切れてつなぎ直す。広告だけの変更では中継に触らない。
      # ポートを取れなくても常駐は続ける。終えると、ダッシュボードから元へ戻せなくなる。
      if relay_changed?(previous, updated)
        relay_host.start(updated.relay)
      else
        # 件名の印は、動いている中継へそのまま渡す。次の通知から使われ、PC 版との接続は切れない。
        relay_host.title_prefix = updated.relay.title_prefix
        relay_host.advertise = updated.relay.advertise if previous.relay.advertise != updated.relay.advertise
      end

      # フィルタ、既定の通知設定、アプリ別ルールは、設定の差し替え 1 回で次の通知から使われる。
      root = updated.to_root
      core.relay.config = root
      core.sleep.config = root.sleep
      core.icons.clear

      if previous.battery.to_json != updated.battery.to_json
        core.battery.configure(updated.battery.enabled, updated.battery.low_percent, updated.battery.critical_percent)
      end
      # 通知元は、自分の設定が変わったものだけを作り直す。
      # 変わっていないものまで作り直すと、障害検知は続いている障害をもう一度知らせてしまう。
      if previous.desktop.to_json != updated.desktop.to_json
        parts.desktop = replace_source(core.relay, parts.desktop, build_desktop(updated))
      end
      # 障害検知は、有効のまま変えたときは設定だけを差し替える。
      # 作り直すと、見てきた状態を失う。作り直した直後の障害は「初めて見た状態」として知らせないので、
      # 継続時間を計っている途中の障害が、知らせないまま通知済みになる。
      if previous.service_status.to_json != updated.service_status.to_json
        inner = parts.status.try(&.inner).as?(ServiceStatus::Repository)
        if inner && updated.service_status.enabled
          inner.settings = status_settings(updated)
        else
          parts.status = replace_source(core.relay, parts.status, build_status(updated, pc_connected))
        end
      end
      nil
    end

    # 中継が持つ通知元を入れ替える。前のものは止め、新しいものを始める。
    private def replace_source(relay : Notify::RelayUsecase, previous : T?, replacement : T?) : T? forall T
      if previous
        previous.stop rescue nil
        relay.sources.delete(previous)
      end
      if replacement
        relay.sources << replacement
        guard("通知元 #{replacement.source_id} の開始") { replacement.start }
      end
      replacement
    end

    # 中継を作り直す必要のある変更か。
    private def relay_changed?(previous : Frame::Config, config : Frame::Config) : Bool
      previous.relay.enabled != config.relay.enabled ||
        previous.relay.port != config.relay.port ||
        previous.relay.token != config.relay.token
    end

    private def build_desktop(config) : DesktopNotification::Repository?
      return nil unless config.desktop.enabled

      DesktopNotification::Repository.new(DesktopNotification::Settings.from_json(config.desktop.to_json), VERSION)
    end

    # 外部サービスの障害検知。PC 版が中継につないでいる間は PC 版に任せる。
    private def build_status(config, pc_connected : -> Bool) : FrameSources::DeferredSource?
      return nil unless config.service_status.enabled

      repository = ServiceStatus::Repository.new(
        ServiceStatus::HttpFeedClient.new("KxNotifyUtils/#{VERSION}"),
        status_settings(config),
        ServiceStatus::Texts.new(
          degraded: KxNotifyUtilsFrame.t("notify.service_status.degraded"),
          major_outage: KxNotifyUtilsFrame.t("notify.service_status.major_outage"),
          recovered: KxNotifyUtilsFrame.t("notify.service_status.recovered"),
        ),
      )
      FrameSources::DeferredSource.new(repository, pc_connected)
    end

    # 設定の写しを渡す。同じものを渡すと、画面の下書きを書き換えたときに動作まで変わる。
    private def status_settings(config) : ServiceStatus::Settings
      ServiceStatus::Settings.from_json(config.service_status.to_json)
    end

    # SteamVR のダッシュボードのタブを組み立てる。
    #
    # snapshot は画面へ出す内容を、change は設定画面で押された操作を、input はキーボードで打った文字を受け取る。
    private def build_dashboard(
      config, snapshot : -> Dashboard::Snapshot, change : Proc(String, Int32, Nil), input : Proc(String, String, Nil),
    ) : Dashboard::Usecase?
      return nil unless config.dashboard.enabled

      view = Dashboard::View.new(->(key : String, vars : Hash(String, String)) { KxNotifyUtilsFrame.t(key, vars) })
      font = KxNotifyUtilsFrame.t("dashboard.font_family")
      Dashboard::Usecase.new(
        Dashboard::OpenVROverlay.new(config.dashboard.openvr_library_path),
        view,
        KxNotifyUtilsFrame.t("dashboard.tab_name"),
        -> do
          canvas = Dashboard::CairoCanvas.create(Dashboard::View::WIDTH, Dashboard::View::HEIGHT)
          canvas.try(&.font_family=(font))
          canvas.as(Dashboard::Canvas?)
        end,
        snapshot,
        -> { Dashboard::CairoCanvas.create(Dashboard::Icon::SIZE, Dashboard::Icon::SIZE).as(Dashboard::Canvas?) },
        change,
        input,
        icon_inverted: Dashboard::Icon.inverted?(VERSION),
      )
    end

    # 1 つの失敗で常駐を落とさない。通知元とダッシュボードは、無くても中継は続けられる。
    private def guard(name : String, &) : Nil
      yield
    rescue exception
      Log.error(exception: exception) { "#{name}の処理で例外が出た" }
    end

    # 終了のシグナルを受ける。systemd は止めるときに SIGTERM を送る。
    private def trap_signals : Nil
      Signal::INT.trap { request_stop }
      Signal::TERM.trap { request_stop }
    end

    # 終了を頼む。何度頼まれても待たない。
    #
    # 頼みは 1 つ溜まっていれば足りる。溜まっているところへ送ると、受け取られるまで送る側が止まる。
    # 設定画面の終了は主ループの中から頼むので、そこで止まると受け取る者がいなくなり、常駐が固まる。
    private def request_stop : Nil
      select
      when @stop.send(nil)
      else
      end
    end

    # 1 拍ぶん待ち、その間に終了を頼まれたかを返す。
    private def stop_requested? : Bool
      select
      when @stop.receive
        true
      when timeout(TICK)
        false
      end
    end

    # ファイルと標準エラーの両方へ書く。
    # systemd 下では標準エラーが journald へ渡るため、`journalctl --user -u` でも同じログが読める。
    private def setup_logging(level : String) : Nil
      severity = Runtime::Logging.severity(level)
      file = Runtime::DailyFileBackend.new(Frame::Paths.log_directory)
      stderr = ::Log::IOBackend.new(STDERR, dispatcher: :sync)
      ::Log.setup do |config|
        config.bind("*", severity, file)
        config.bind("*", severity, stderr)
      end
    end
  end

  # 常駐以外のコマンド。
  class Tool
    def initialize
      ::Log.setup(:warn, ::Log::IOBackend.new(STDERR, dispatcher: :sync))
    end

    # 実行ファイルの場所でユニットを書き出して起動する。共有トークンが無ければここで決める。
    #
    # token を渡されたらそれを使う。PC 版からのインストールが、PC 版の決めたトークンを渡してくる。
    def install(token : String?) : Int32
      config = load_config
      return 1 unless config

      if token
        unless FrameRelay::Token.valid?(token)
          STDERR.puts t("frame.install.token_invalid")
          return 2
        end
        config.relay.token = token
      elsif config.relay.token.empty?
        config.relay.token = FrameRelay::Token.generate
      end
      config.save(Frame::Paths.config_path)

      unless Frame::Systemd.install(Frame::Paths.executable_path)
        STDERR.puts t("frame.install.systemd_failed")
        return 1
      end

      puts t("frame.install.done")
      Frame::DesktopEntry.write(Frame::Paths.executable_path)
      puts t("frame.install.desktop_entry", {"path" => Frame::Paths.desktop_entry_path})
      print_token(config)
      0
    rescue exception : ArgumentError | File::Error
      STDERR.puts exception.message
      1
    end

    # ユニットを止めて消す。設定と実行ファイルは残す。消し方は案内する。
    def uninstall : Int32
      Frame::Systemd.uninstall
      # 一覧の項目は、ユニットの解除に失敗しても消す。残すと、選んでも起動できない項目が並ぶ。
      Frame::DesktopEntry.delete
      puts t("frame.uninstall.done", {
        "executable" => Frame::Paths.executable_path,
        "config"     => Frame::Paths.config_directory,
        "state"      => Frame::Paths.state_directory,
      })
      0
    end

    def status : Int32
      config = load_config
      return 1 unless config

      systemctl = Frame::Systemd::Systemctl.new
      puts t("frame.status.version", {"version" => VERSION})
      puts t(Frame::Systemd.installed? ? "frame.status.installed" : "frame.status.not_installed")
      puts t(systemctl.active? ? "frame.status.active" : "frame.status.inactive")
      if Frame::Systemd.installed?
        puts t(Frame::Systemd.autostart_enabled? ? "frame.autostart.current.on" : "frame.autostart.current.off")
      end
      puts t("frame.status.relay", {
        "port"  => config.relay.port.to_s,
        "state" => t(config.relay.enabled ? "frame.status.enabled" : "frame.status.disabled"),
      })
      puts t(config.relay.token.empty? ? "frame.status.token_missing" : "frame.status.token_set")
      reachable = xsoverlay_listening?(config.xsoverlay.websocket_port)
      puts t(reachable ? "frame.status.xsoverlay_up" : "frame.status.xsoverlay_down", {
        "port" => config.xsoverlay.websocket_port.to_s,
      })
      0
    end

    # 常駐のユニットを起動する。設定画面から終了した常駐と、自動起動を切った常駐を戻すときに使う。
    # ダッシュボードのアイコンの「閉じる」で消したタブも、これで戻る。
    # 既に動いていれば systemd は何もしない。
    def start : Int32
      return not_installed unless Frame::Systemd.installed?
      # 「閉じる」でタブを休ませている常駐は動いているので、systemd に起動を頼んでも何も起きない。
      # 休みの記録を消し、常駐にそれを見てタブを出し直させる。
      Frame::Standby.clear(Frame::Paths.standby_state_path)
      if Frame::Systemd.start
        puts t("frame.service.started")
        0
      else
        STDERR.puts t("frame.service.start_failed")
        1
      end
    end

    # 常駐のユニットを止める。自動起動の設定は変えない。
    def stop : Int32
      return not_installed unless Frame::Systemd.installed?
      if Frame::Systemd.stop
        puts t("frame.service.stopped")
        0
      else
        STDERR.puts t("frame.service.stop_failed")
        1
      end
    end

    # 自動起動の状態を見せる。target（on、off）を渡せばそちらへ切り替える。
    #
    # 状態は systemd のユニットの enable そのもので、設定ファイルには持たない。
    # 切り替えても今の常駐は起動も停止もしない。
    def autostart(target : String?) : Int32
      return not_installed unless Frame::Systemd.installed?
      current = Frame::Systemd.autostart_enabled?
      unless target
        puts t(current ? "frame.autostart.current.on" : "frame.autostart.current.off")
        return 0
      end

      enabled = target == "on"
      if enabled == current
        puts t(current ? "frame.autostart.unchanged.on" : "frame.autostart.unchanged.off")
        return 0
      end
      unless Frame::Systemd.set_autostart(enabled)
        STDERR.puts t("frame.autostart.failed")
        return 1
      end
      puts t(enabled ? "frame.autostart.changed.on" : "frame.autostart.changed.off")
      0
    end

    private def not_installed : Int32
      STDERR.puts t("frame.service.not_installed")
      1
    end

    # 共有トークンを表示する。reset なら作り直し、常駐が動いていれば起動し直す。
    def token(reset : Bool) : Int32
      config = load_config
      return 1 unless config

      if reset
        config.relay.token = FrameRelay::Token.generate
        config.save(Frame::Paths.config_path)
        systemctl = Frame::Systemd::Systemctl.new
        Frame::Systemd.restart(systemctl) if systemctl.active?
        puts t("frame.token.reset")
      end

      if config.relay.token.empty?
        STDERR.puts t("frame.status.token_missing")
        return 1
      end
      print_token(config)
      0
    rescue exception : File::Error
      STDERR.puts exception.message
      1
    end

    # 新しい版があれば置き換え、常駐が動いていれば起動し直す。
    #
    # auto はタイマーから起きたことを表す。設定で自動更新を切っていれば何もしない。
    def update(auto : Bool) : Int32
      config = load_config
      return 1 unless config
      return 0 if auto && !config.update.auto_update

      repository = ::Update::GitHubRepository.new("KxNotifyUtils/#{VERSION}", ::Update::FRAME_ASSET_NAME)
      updater = Frame::Updater.new(
        repository, VERSION, Frame::Paths.executable_path, Frame::Paths.staged_executable_path,
        Frame::Paths.update_lock_path,
        Frame::UpdateStateStore.new(Frame::Paths.update_state_path),
        ->(path : String, tag : String) { Frame::Updater::Preflight.verify(path, tag) })
      result = updater.run(config.update.channel)
      case result
      in .updated?
        puts t("frame.update.updated", {"version" => updater.updated_tag || ""})
        systemctl = Frame::Systemd::Systemctl.new
        Frame::Systemd.restart(systemctl) if systemctl.active?
        0
      in .up_to_date?
        puts t("frame.update.up_to_date", {"version" => VERSION})
        0
      in .unavailable?
        puts t("frame.update.unavailable")
        # タイマーから起きたときは失敗にしない。回線が無いだけで、ユニットが失敗の状態で残る。
        auto ? 0 : 1
      in .busy?
        puts t("frame.update.busy")
        0
      in .failed?
        STDERR.puts t("frame.update.failed")
        1
      end
    end

    private def t(key : String, vars : Hash(String, String) = {} of String => String) : String
      KxNotifyUtilsFrame.t(key, vars)
    end

    private def print_token(config : Frame::Config) : Nil
      puts t("frame.token.show", {"token" => config.relay.token, "port" => config.relay.port.to_s})
    end

    private def load_config : Frame::Config?
      Frame::Config.load(Frame::Paths.config_path)
    rescue exception : Frame::Config::InvalidError
      STDERR.puts t("frame.config_invalid", {"path" => Frame::Paths.config_path})
      exception.errors.each { |error| STDERR.puts "  #{error}" }
      nil
    end

    # Frame の XSOverlay が待ち受けているか。つないですぐ閉じる。
    private def xsoverlay_listening?(port : Int32) : Bool
      TCPSocket.new("127.0.0.1", port, connect_timeout: 1.second).close
      true
    rescue Socket::Error | IO::Error
      false
    end
  end

  # 設定ファイルに書かれた言語。読めなければ auto とする。誤りの知らせは、このあとの読み込みに任せる。
  def self.configured_language : String
    Frame::Config.load(Frame::Paths.config_path).language
  rescue
    "auto"
  end

  # コマンドを解釈して実行し、終了コードを返す。
  def self.main(args : Array(String)) : Int32
    # 更新の確認と障害検知は HTTPS を使う。どのコマンドでも、接続を作る前に認証局の証明書の場所を決める。
    Runtime::CaBundle.configure
    Runtime::I18n.locale = resolve_locale(language: configured_language)

    parsed = Frame::CLI.parse(args)
    if error = parsed.error
      STDERR.puts t(error) unless error.empty?
      STDERR.puts t("frame.cli.usage")
      return 2
    end

    case parsed.command
    in .run?       then Resident.new.run
    in .install?   then Tool.new.install(parsed.token)
    in .uninstall? then Tool.new.uninstall
    in .status?    then Tool.new.status
    in .token?     then Tool.new.token(parsed.flag)
    in .update?    then Tool.new.update(parsed.flag)
    in .start?     then Tool.new.start
    in .stop?      then Tool.new.stop
    in .autostart? then Tool.new.autostart(parsed.target)
    in .version?
      puts VERSION
      0
    in .help?
      puts t("frame.cli.usage")
      0
    end
  rescue exception : Frame::Config::InvalidError
    STDERR.puts t("frame.config_invalid", {"path" => Frame::Paths.config_path})
    exception.errors.each { |error| STDERR.puts "  #{error}" }
    1
  end
end

exit KxNotifyUtilsFrame.main(ARGV)
