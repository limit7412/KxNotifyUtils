require "../spec_helper"
require "../../src/frame/systemd"

# 呼び出しを記録する systemctl。fail に入れた先頭の引数の呼び出しは失敗を返す。
private class RecordingSystemctl < Frame::Systemd::Systemctl
  getter calls = [] of Array(String)
  property fail = [] of String

  def run(arguments : Array(String)) : Bool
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
end
