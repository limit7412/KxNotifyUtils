require "../spec_helper"
require "../../src/frame/config"
require "../../src/frame/paths"

private def with_directory(&)
  directory = File.join(Dir.tempdir, "kxnotifyutils-frame-#{Random::Secure.hex(6)}")
  Dir.mkdir_p(directory)
  begin
    yield directory
  ensure
    FileUtils.rm_rf(directory)
  end
end

describe Frame::Config do
  it "ファイルが無ければ既定値を返す" do
    with_directory do |directory|
      config = Frame::Config.load(File.join(directory, "frame.json"))

      config.relay.enabled.should be_true
      config.relay.port.should eq FrameRelay::DEFAULT_PORT
      config.relay.token.should eq ""
      config.relay.title_prefix.should eq "PC: "
      config.xsoverlay.websocket_port.should eq 42070
      config.update.auto_update.should be_true
      config.update.channel.should eq "stable"
    end
  end

  it "書き出したものを読み戻せる" do
    with_directory do |directory|
      path = File.join(directory, "nested", "frame.json")
      config = Frame::Config.new
      config.relay.token = "0123456789abcdef0123456789abcdef"
      config.relay.port = 42099
      config.save(path)

      loaded = Frame::Config.load(path)
      loaded.relay.token.should eq "0123456789abcdef0123456789abcdef"
      loaded.relay.port.should eq 42099
    end
  end

  # Frame 版は Linux でしか動かない。POSIX の権限とパスの決まりに拠る確認は、Windows の CI では行わない。
  {% unless flag?(:windows) %}
    it "トークンを含むので、持ち主だけが読める権限で書く" do
      with_directory do |directory|
        path = File.join(directory, "frame.json")
        Frame::Config.new.save(path)

        (File.info(path).permissions.value & 0o077).should eq 0
      end
    end
  {% end %}

  it "バッテリーのしきい値は、範囲と大小を確かめる" do
    config = Frame::Config.new
    config.validate.should be_empty

    config.battery.critical_percent = 30
    config.validate.should contain("battery.critical_percent は battery.low_percent より小さくする")

    config.battery.low_percent = 100
    config.validate.should contain("battery.low_percent と battery.critical_percent は 1 から 99 で指定する")
  end

  it "通知の扱いを決める項目は、Windows 版と同じ検証を通す" do
    config = Frame::Config.new
    config.defaults.opacity = 1.5
    config.rules << Config::Rule.new("")
    config.sleep.schedule.start_time = "25:00"
    config.log_level = "loud"
    config.language = "fr"
    config.service_status.polling_interval_s = 1
    errors = config.validate

    errors.any?(&.includes?("opacity")).should be_true
    errors.any?(&.includes?("match_app_id")).should be_true
    errors.any?(&.includes?("sleep.schedule.start")).should be_true
    errors.any?(&.includes?("log_level")).should be_true
    errors.any?(&.includes?("language")).should be_true
    errors.any?(&.includes?("polling_interval_s")).should be_true
  end

  it "通知の扱いを決める項目を、Windows 版の設定の形へ写す" do
    config = Frame::Config.new
    config.filter.apps = ["org.kde.spectacle"]
    config.defaults.timeout = 3.0
    rule = Config::Rule.new("vesktop")
    rule.sound = "warning"
    config.rules << rule
    config.sleep.schedule.enabled = true
    config.sleep.manual_duration_h = 4
    root = config.to_root

    root.filter.allow?("org.kde.spectacle").should be_false
    root.resolve_rule("vesktop").sound.should eq "warning"
    root.resolve_rule("other").timeout.should eq 3.0
    root.sleep.schedule.enabled.should be_true
    root.sleep.manual_duration_h.should eq 4
    root.sleep.oyasumivr.enabled.should be_false
    # 写しなので、書き換えても元の設定は変わらない。
    root.filter.apps.clear
    config.filter.apps.should eq ["org.kde.spectacle"]
  end

  it "前の版の設定ファイルを、そのまま読める" do
    with_directory do |directory|
      path = File.join(directory, "frame.json")
      File.write(path, <<-JSON)
        {
          "relay": {"enabled": true, "port": 42071, "token": "abcdefghijklmnop", "advertise": true},
          "xsoverlay": {"websocket_port": 42070},
          "update": {"auto_update": true, "channel": "stable"},
          "battery": {"enabled": true, "low_percent": 25, "critical_percent": 10},
          "service_status": {"enabled": false},
          "dashboard": {"enabled": true, "openvr_library_path": ""},
          "log_level": "info"
        }
        JSON

      config = Frame::Config.load(path)
      # 前の版の既定のポートは XSOverlay と重なるので、いまの既定へ読み替える。
      config.relay.port.should eq FrameRelay::DEFAULT_PORT
      config.relay.token.should eq "abcdefghijklmnop"
      config.battery.low_percent.should eq 25
      config.service_status.enabled.should be_false
      config.service_status.service_enabled?("vrchat").should be_true
      config.desktop.enabled.should be_true
      config.rules.should be_empty
      config.language.should eq "auto"
    end
  end

  it "中継の既定のポートは、XSOverlay の使うポートと重ならない" do
    [42069, 42070, 42071].should_not contain(FrameRelay::DEFAULT_PORT)
    FrameRelay::LEGACY_PORT.should eq 42071
  end

  it "読み替えたポートは、書き出すと設定ファイルにも残る" do
    with_directory do |directory|
      path = File.join(directory, "frame.json")
      File.write(path, %({"relay": {"port": 42071, "token": "abcdefghijklmnop"}}))

      Frame::Config.load(path).save(path)

      JSON.parse(File.read(path))["relay"]["port"].as_i.should eq FrameRelay::DEFAULT_PORT
    end
  end

  it "自分で決めた中継のポートは読み替えない" do
    with_directory do |directory|
      path = File.join(directory, "frame.json")
      File.write(path, %({"relay": {"port": 50000}}))

      Frame::Config.load(path).relay.port.should eq 50000
    end
  end

  it "画面で変えた項目だけを、設定ファイルの内容へ載せる" do
    base = Frame::Config.new
    updated = base.copy
    updated.battery.low_percent = 35
    updated.filter.apps = ["a"]
    rule = Config::Rule.new("vesktop")
    rule.timeout = 4.0
    updated.rules << rule
    # 設定ファイルは、常駐が起動したあとに手で書き換えられている。
    disk = base.copy
    disk.relay.port = 50000
    disk.battery.critical_percent = 5
    disk.filter.mode = Config::FilterMode::Whitelist

    merged = Frame::Config.merge(base, updated, disk)
    merged.battery.low_percent.should eq 35
    merged.battery.critical_percent.should eq 5
    merged.relay.port.should eq 50000
    merged.filter.mode.should eq Config::FilterMode::Whitelist
    merged.filter.apps.should eq ["a"]
    merged.rules.map(&.match_app_id).should eq ["vesktop"]
  end

  it "アプリ別ルールの上書きをやめた項目は、設定ファイルからも外す" do
    base = Frame::Config.new
    rule = Config::Rule.new("vesktop")
    rule.timeout = 4.0
    base.rules << rule
    updated = base.copy
    updated.rules[0].timeout = nil

    Frame::Config.merge(base, updated, base.copy).rules[0].timeout.should be_nil
  end

  it "書かれていない項目は既定値になる" do
    with_directory do |directory|
      path = File.join(directory, "frame.json")
      File.write(path, %({"relay": {"port": 42099}}))

      config = Frame::Config.load(path)
      config.relay.port.should eq 42099
      config.relay.advertise.should be_true
      config.log_level.should eq "info"
    end
  end

  it "誤りのある設定では、既定値で動かさずに例外を投げる" do
    with_directory do |directory|
      path = File.join(directory, "frame.json")
      prefix = "印" * (FrameRelay::MAX_TITLE_PREFIX + 1)
      File.write(path, %({"relay": {"port": 0, "token": "short", "title_prefix": "#{prefix}"}, "update": {"channel": "nightly"}}))

      error = expect_raises(Frame::Config::InvalidError) { Frame::Config.load(path) }
      error.errors.size.should eq 4
    end
  end

  it "JSON として読めない設定でも例外を投げる" do
    with_directory do |directory|
      path = File.join(directory, "frame.json")
      File.write(path, "{")

      expect_raises(Frame::Config::InvalidError) { Frame::Config.load(path) }
    end
  end
end

# Frame 版は Linux でしか動かない。POSIX の権限とパスの決まりに拠る確認は、Windows の CI では行わない。
{% unless flag?(:windows) %}
  describe Frame::Paths do
    it "XDG の環境変数に従う" do
      env = {"HOME" => "/home/deck", "XDG_CONFIG_HOME" => "/data/config", "XDG_STATE_HOME" => "/data/state"}

      Frame::Paths.config_path(env).should eq "/data/config/KxNotifyUtils/frame.json"
      Frame::Paths.log_directory(env).should eq "/data/state/KxNotifyUtils/logs"
      Frame::Paths.systemd_directory(env).should eq "/data/config/systemd/user"
    end

    it "環境変数が無いか相対パスなら、ホームの下の既定値を使う" do
      env = {"HOME" => "/home/deck", "XDG_CONFIG_HOME" => "relative", "XDG_STATE_HOME" => ""}

      Frame::Paths.config_path(env).should eq "/home/deck/.config/KxNotifyUtils/frame.json"
      Frame::Paths.state_directory(env).should eq "/home/deck/.local/state/KxNotifyUtils"
    end
  end
{% end %}
