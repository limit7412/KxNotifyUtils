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
      File.write(path, %({"relay": {"port": 0, "token": "short"}, "update": {"channel": "nightly"}}))

      error = expect_raises(Frame::Config::InvalidError) { Frame::Config.load(path) }
      error.errors.size.should eq 3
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
