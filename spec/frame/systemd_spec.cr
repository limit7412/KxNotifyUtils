require "../spec_helper"
require "../../src/frame/systemd"

# 呼び出しを記録する systemctl。fail に入れた先頭の引数の呼び出しは失敗を返す。
private class RecordingSystemctl < Frame::Systemd::Systemctl
  getter calls = [] of Array(String)
  property fail = [] of String

  def run(arguments : Array(String), quiet : Bool = false) : Bool
    @calls << arguments
    !@fail.includes?(arguments.first)
  end

  def active? : Bool
    true
  end
end

private def with_unit_directory(&)
  directory = File.join(Dir.tempdir, "kxnotifyutils-systemd-#{Random::Secure.hex(6)}")
  begin
    yield directory
  ensure
    FileUtils.rm_rf(directory)
  end
end

describe Frame::Systemd do
  describe ".unit" do
    it "実行ファイルのパスを埋める" do
      unit = Frame::Systemd.unit("/home/deck/.local/bin/kx-notify-utils")

      unit.should contain %(ExecStart="/home/deck/.local/bin/kx-notify-utils" run)
      unit.should_not contain "@EXECUTABLE@"
    end

    it "パスの % は systemd の指定子として読まれないよう重ねる" do
      Frame::Systemd.unit("/home/deck/100%/kx-notify-utils").should contain "/home/deck/100%%/kx-notify-utils"
    end

    it "ExecStart の書式を壊す文字を含むパスは受け付けない" do
      ["/home/de\"ck/x", "/home/de\nck/x", "/home/de\\ck/x"].each do |path|
        expect_raises(ArgumentError) { Frame::Systemd.unit(path) }
      end
    end

    it "自動更新のユニットは update --auto を呼ぶ" do
      units = Frame::Systemd.units("/home/deck/.local/bin/kx-notify-utils")

      units[Frame::Systemd::UPDATE_UNIT_NAME].should contain %(ExecStart="/home/deck/.local/bin/kx-notify-utils" update --auto)
      units.keys.should eq [
        Frame::Systemd::UNIT_NAME, Frame::Systemd::UPDATE_UNIT_NAME, Frame::Systemd::UPDATE_TIMER_NAME,
      ]
    end
  end

  # リンクを作る権限は Windows では普通のユーザーに無い。Frame 版が動くのは Linux だけである。
  {% unless flag?(:windows) %}
    describe ".autostart_enabled?" do
      it "enable が置くリンクがあれば有効、無ければ無効と読む" do
        with_unit_directory do |directory|
          Frame::Systemd.autostart_enabled?(directory).should be_false

          wants = File.join(directory, "default.target.wants")
          Dir.mkdir_p(wants)
          # リンクの先が無くても、リンクがあれば有効である。systemd もリンクの有無で決める。
          File.symlink(File.join(directory, Frame::Systemd::UNIT_NAME), File.join(wants, Frame::Systemd::UNIT_NAME))
          Frame::Systemd.autostart_enabled?(directory).should be_true
        end
      end
    end
  {% end %}

  describe ".set_autostart" do
    it "enable と disable を呼び、起動と停止はしない" do
      systemctl = RecordingSystemctl.new

      Frame::Systemd.set_autostart(true, systemctl).should be_true
      Frame::Systemd.set_autostart(false, systemctl).should be_true
      systemctl.calls.should eq [
        ["enable", "--quiet", Frame::Systemd::UNIT_NAME],
        ["disable", "--quiet", Frame::Systemd::UNIT_NAME],
      ]
    end

    it "systemctl が失敗したら false を返す" do
      systemctl = RecordingSystemctl.new
      systemctl.fail = ["disable"]
      Frame::Systemd.set_autostart(false, systemctl).should be_false
    end
  end

  describe ".start と .stop" do
    it "起動は、回数の制限を解いてから行う。解けなくても起動する" do
      systemctl = RecordingSystemctl.new
      systemctl.fail = ["reset-failed"]

      Frame::Systemd.start(systemctl).should be_true
      systemctl.calls.should eq [["reset-failed", Frame::Systemd::UNIT_NAME], ["start", Frame::Systemd::UNIT_NAME]]
    end

    it "停止は、自動起動の設定に触らない" do
      systemctl = RecordingSystemctl.new

      Frame::Systemd.stop(systemctl).should be_true
      systemctl.calls.should eq [["stop", Frame::Systemd::UNIT_NAME]]
    end
  end

  describe ".install" do
    it "ユニットを書き出し、有効にして起動する" do
      with_unit_directory do |directory|
        systemctl = RecordingSystemctl.new

        Frame::Systemd.install("/opt/kx-notify-utils", directory, systemctl).should be_true
        Frame::Systemd.installed?(directory).should be_true
        File.exists?(File.join(directory, Frame::Systemd::UPDATE_TIMER_NAME)).should be_true
        systemctl.calls.should eq [
          ["daemon-reload"],
          ["enable", Frame::Systemd::UNIT_NAME],
          ["restart", Frame::Systemd::UNIT_NAME],
          ["enable", "--now", Frame::Systemd::UPDATE_TIMER_NAME],
        ]
      end
    end

    it "systemctl が失敗したら、続きを呼ばずに偽を返す" do
      with_unit_directory do |directory|
        systemctl = RecordingSystemctl.new
        systemctl.fail = ["daemon-reload"]

        Frame::Systemd.install("/opt/kx-notify-utils", directory, systemctl).should be_false
        systemctl.calls.size.should eq 1
      end
    end
  end

  describe ".uninstall" do
    it "止めて無効にし、ユニットを消す" do
      with_unit_directory do |directory|
        systemctl = RecordingSystemctl.new
        Frame::Systemd.install("/opt/kx-notify-utils", directory, systemctl)
        systemctl.calls.clear

        Frame::Systemd.uninstall(directory, systemctl).should be_true
        Frame::Systemd.installed?(directory).should be_false
        Dir.children(directory).should be_empty
        systemctl.calls.should eq [
          ["disable", "--now", Frame::Systemd::UPDATE_TIMER_NAME],
          ["disable", "--now", Frame::Systemd::UNIT_NAME],
          ["daemon-reload"],
        ]
      end
    end

    it "無効にするのに失敗しても、ユニットは消す" do
      with_unit_directory do |directory|
        systemctl = RecordingSystemctl.new
        Frame::Systemd.install("/opt/kx-notify-utils", directory, systemctl)
        systemctl.fail = ["disable"]

        Frame::Systemd.uninstall(directory, systemctl).should be_true
        Frame::Systemd.installed?(directory).should be_false
      end
    end
  end

  it "今すぐの更新は、常駐とは別のユニットで update を呼ぶ" do
    Frame::Systemd.manual_update_arguments("/home/deck/.local/bin/kx-notify-utils").should eq [
      "--user", "--unit=kx-notify-utils-manual-update", "--collect", "--quiet",
      "/home/deck/.local/bin/kx-notify-utils", "update",
    ]
  end
end
