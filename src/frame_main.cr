require "log"
require "socket"

require "./frame/cli"
require "./frame/config"
require "./frame/dashboard_settings"
require "./frame/paths"
require "./frame/systemd"
require "./frame/updater"
require "./dashboard/cairo"
require "./dashboard/frame_presenter"
require "./dashboard/openvr_overlay"
require "./dashboard/usecase"
require "./frame_relay/discovery"
require "./frame_relay/models"
require "./frame_relay/server"
require "./frame_sources/runner"
require "./runtime/i18n"
require "./runtime/logging"
require "./service_status/repository"
require "./update/repository"
require "./xsoverlay/models"
require "./xsoverlay/websocket_repository"

# Frame 版の composition root。
#
# Steam Frame（aarch64 の SteamOS）の中で常駐し、PC 版から受けた通知を Frame の XSOverlay へ渡す。
# Windows 版（main.cr）とは実行ファイルを分けてある。トレイも設定ウィンドウも Windows の通知の取得も
# Frame には対応物が無く、共有するのは中継、XSOverlay への送信、更新の確認である。
module KxNotifyUtilsFrame
  # リリースのワークフローが、タグから決めた値を KXNOTIFYUTILS_VERSION で渡す。
  # 手元のビルドでは渡らないため、リリース版と見分けが付く既定値を使う。
  VERSION = {{ (env("KXNOTIFYUTILS_VERSION") || "") == "" ? "0.1.0-dev" : env("KXNOTIFYUTILS_VERSION") }}

  Log = ::Log.for("main")

  def self.t(key : String, vars : Hash(String, String) = {} of String => String) : String
    Runtime::I18n.t(key, vars)
  end

  # 表示の言語を環境変数から決める。日本語でなければ英語にする。
  def self.resolve_locale(env = ENV) : String
    value = env["LC_ALL"]?.presence || env["LC_MESSAGES"]?.presence || env["LANG"]?.presence || ""
    value.downcase.starts_with?("ja") ? "ja" : "en"
  end

  # Frame の XSOverlay へつなぐシンクを作る。Frame の中なので、相手は常に自分自身である。
  def self.upstream(config : Frame::Config) : XSOverlay::WebsocketRepository
    settings = XSOverlay::Settings.new
    settings.host = "127.0.0.1"
    settings.websocket_port = config.xsoverlay.websocket_port
    XSOverlay::WebsocketRepository.new(settings)
  end

  # 常駐。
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

      if config.relay.enabled && config.relay.token.empty?
        # トークンが無いまま受け付けると、同じ LAN のどの機器からでも通知を出せてしまう。
        Log.error { "共有トークンが設定されていない。`#{Frame::Paths::EXECUTABLE_NAME} install` を実行する必要がある" }
        STDERR.puts KxNotifyUtilsFrame.t("frame.run.no_token")
        return 1
      end

      upstream = KxNotifyUtilsFrame.upstream(config)
      recent = Dashboard::Recent.new
      # 中継と通知元は、ダッシュボードから設定を変えると作り直す。
      # 以下の Proc は parts を通して見るので、作り直したあとのものを見る。
      parts = Parts.new(config)

      if config.relay.enabled
        begin
          parts.server = start_relay(config, upstream, recent)
        rescue exception : Socket::Error
          Log.error(exception: exception) { "中継のポート #{config.relay.port} で待ち受けられなかった" }
          return 1
        end
        parts.advertiser = build_advertiser(config)
      else
        Log.warn { "中継が無効になっている（relay.enabled）。PC 版からの通知は受け付けない" }
      end

      pc_connected = -> { parts.server.try(&.client_count.>(0)) || false }
      parts.sources = build_sources(config, upstream, pc_connected, recent)
      translate = ->(key : String, vars : Hash(String, String)) { KxNotifyUtilsFrame.t(key, vars) }
      presenter = Dashboard::FramePresenter.new(translate)
      # ダッシュボードで押された操作。画面を描いている途中で作り直さないよう、溜めておいて拍の終わりに行う。
      events = [] of Proc(Nil)
      # 設定画面で押した値は下書きへ入り、保存のボタンで書き出して反映する。
      draft = Frame::DashboardDraft.new(
        -> { parts.config },
        translate,
        ->(updated : Frame::Config, keys : Array(String)) { change_config(parts, updated, keys, upstream, pc_connected, recent) },
      )
      dashboard = build_dashboard(
        config,
        -> do
          reading = parts.sources.try(&.battery_reading)
          presenter.snapshot(Dashboard::FrameState.new(
            version: VERSION,
            xsoverlay_connected: upstream.connected?,
            relay_enabled: !parts.server.nil?,
            relay_port: parts.config.relay.port,
            pc_clients: parts.server.try(&.client_count) || 0,
            battery: reading.try { |value| Dashboard::BatteryStatus.new(value.percent, value.charging) },
            suppressing: parts.sources.try(&.suppressing?) || false,
            recent: recent.entries.dup,
          )).copy_with(settings: draft.tabs, settings_bar: draft.bar)
        end,
        ->(key : String, direction : Int32) { events << -> { draft.press(key, direction) }; nil },
        ->(key : String, text : String) { events << -> { draft.input(key, text) }; nil },
      )

      upstream.start
      parts.advertiser.try(&.start)
      parts.sources.try(&.start)

      trap_signals
      until stop_requested?
        guard("通知元") { parts.sources.try(&.tick) }
        guard("ダッシュボード") { dashboard.try(&.tick) }
        until events.empty?
          event = events.shift
          guard("設定の変更") { event.call }
        end
      end
      0
    ensure
      dashboard.try(&.stop) rescue nil
      parts.try(&.sources).try(&.stop) rescue nil
      parts.try(&.advertiser).try(&.stop)
      parts.try(&.server).try(&.stop)
      upstream.try(&.stop)
      Log.info { "KxNotifyUtils（Frame 版）を終了する" }
    end

    # 設定に合わせて作り直すもの。
    private class Parts
      property config : Frame::Config
      property server : FrameRelay::Server?
      property advertiser : FrameRelay::Advertiser?
      property sources : FrameSources::Runner?

      def initialize(@config : Frame::Config)
      end
    end

    # ダッシュボードで保存された設定を書き出し、変わった部分だけを作り直す。
    # できなかったときは、画面へ出す理由の文を返す。
    #
    # 書き出すのは、いまの設定ファイルへ、押された項目だけを載せたものである。
    # 常駐の持っている設定の全体で置き換えると、起動のあとに手で書き換えた項目を失う。
    # 手で書き換えたほかの項目は、ファイルには残るが、起動し直すまで動作には表れない。
    private def change_config(parts : Parts, updated : Frame::Config, keys : Array(String), upstream, pc_connected : -> Bool, recent) : String?
      previous = parts.config
      return nil if updated.to_json == previous.to_json

      # 先に書き出す。読めない、書けないときは動作も変えない。画面と設定ファイルが食い違わないようにする。
      # 読めない設定ファイルは、利用者が直している途中かもしれないので上書きしない。
      begin
        disk = Frame::Config.load(Frame::Paths.config_path)
        merged = keys.reduce(disk) { |current, key| Frame::DashboardSettings.copy(updated, current, key) }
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

      # 中継を始め直すと、つながっている PC 版は切れてつなぎ直す。広告だけの変更では中継に触らない。
      if relay_changed?(previous, updated)
        parts.advertiser.try(&.stop)
        parts.advertiser = nil
        parts.server.try(&.stop)
        parts.server = restart_relay(updated, upstream, recent)
      end
      if relay_changed?(previous, updated) || previous.relay.advertise != updated.relay.advertise
        parts.advertiser.try(&.stop)
        parts.advertiser = parts.server ? build_advertiser(updated) : nil
        parts.advertiser.try(&.start)
      end

      if previous.battery.to_json != updated.battery.to_json
        parts.sources.try(&.battery=(build_battery(updated)))
      end
      if previous.service_status.enabled != updated.service_status.enabled
        parts.sources.try(&.status=(build_status(updated)))
      end
      nil
    end

    # 中継を作って待ち受けを始める。待ち受けられなければ Socket::Error を投げる。
    private def start_relay(config, upstream, recent) : FrameRelay::Server
      relay = FrameRelay::Server.new(upstream, config.relay.token, config.relay.port, VERSION)
      relay.on_forwarded = ->(text : String) do
        FrameRelay::Filter.notification_title(text).try { |title| recent.add(title, Dashboard::RecentEntry::Origin::Pc) }
        nil
      end
      relay.start
      relay
    end

    # 設定を変えたあとに中継を始め直す。始められなければ nil を返し、常駐は続ける。
    #
    # 起動のときと違って、ここで常駐を終えない。終えると、ダッシュボードから元へ戻せなくなる。
    private def restart_relay(config, upstream, recent) : FrameRelay::Server?
      return nil unless config.relay.enabled

      if config.relay.token.empty?
        Log.error { "共有トークンが設定されていないため、中継を始めない。`#{Frame::Paths::EXECUTABLE_NAME} install` を実行する必要がある" }
        return nil
      end
      start_relay(config, upstream, recent)
    rescue exception : Socket::Error
      Log.error(exception: exception) { "中継のポート #{config.relay.port} で待ち受けられなかった" }
      nil
    end

    private def build_advertiser(config) : FrameRelay::Advertiser?
      FrameRelay::Advertiser.new(config.relay.port, VERSION) if config.relay.advertise
    end

    # 中継を作り直す必要のある変更か。
    private def relay_changed?(previous : Frame::Config, config : Frame::Config) : Bool
      previous.relay.enabled != config.relay.enabled ||
        previous.relay.port != config.relay.port ||
        previous.relay.token != config.relay.token
    end

    private def build_battery(config) : FrameSources::BatteryMonitor?
      return nil unless config.battery.enabled

      FrameSources::BatteryMonitor.new(
        FrameSources::SysfsBatteryReader.new, config.battery.low_percent, config.battery.critical_percent)
    end

    private def build_status(config) : ServiceStatus::Repository?
      return nil unless config.service_status.enabled

      ServiceStatus::Repository.new(
        ServiceStatus::HttpFeedClient.new("KxNotifyUtils/#{VERSION}"),
        ServiceStatus::Settings.new,
        ServiceStatus::Texts.new(
          degraded: KxNotifyUtilsFrame.t("notify.service_status.degraded"),
          major_outage: KxNotifyUtilsFrame.t("notify.service_status.major_outage"),
          recovered: KxNotifyUtilsFrame.t("notify.service_status.recovered"),
        ),
      )
    end

    # Frame 版が自分で出す通知元を組み立てる。
    private def build_sources(config, upstream, pc_connected : -> Bool, recent) : FrameSources::Runner
      battery = build_battery(config)
      status = build_status(config)
      FrameSources::Runner.new(
        upstream, battery, status,
        ->(key : String, vars : Hash(String, String)) { KxNotifyUtilsFrame.t(key, vars) },
        pc_connected,
        ->(message : Notify::Message) { recent.add(message.title, Dashboard::RecentEntry::Origin::Frame) },
      )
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
      Signal::INT.trap { @stop.send(nil) rescue nil }
      Signal::TERM.trap { @stop.send(nil) rescue nil }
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
      print_token(config)
      0
    rescue exception : ArgumentError | File::Error
      STDERR.puts exception.message
      1
    end

    # ユニットを止めて消す。設定と実行ファイルは残す。消し方は案内する。
    def uninstall : Int32
      Frame::Systemd.uninstall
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
        File.join(Frame::Paths.state_directory, "update.lock"))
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

  # コマンドを解釈して実行し、終了コードを返す。
  def self.main(args : Array(String)) : Int32
    Runtime::I18n.locale = resolve_locale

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
