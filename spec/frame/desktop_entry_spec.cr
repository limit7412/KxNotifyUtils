require "../spec_helper"
require "../../src/frame/desktop_entry"

private def with_applications(&)
  directory = File.join(Dir.tempdir, "kxnotifyutils-desktop-#{Random::Secure.hex(6)}")
  begin
    yield File.join(directory, "applications", "kx-notify-utils.desktop")
  ensure
    FileUtils.rm_rf(directory)
  end
end

describe Frame::DesktopEntry do
  describe ".content" do
    it "選ぶと start を実行する項目を作る" do
      content = Frame::DesktopEntry.content("/home/deck/.local/bin/kx-notify-utils")

      content.should start_with "[Desktop Entry]\n"
      content.should contain "Name=KxNotifyUtils\n"
      content.should contain %(Exec="/home/deck/.local/bin/kx-notify-utils" start\n)
      content.should contain "TryExec=/home/deck/.local/bin/kx-notify-utils\n"
      content.should contain "Terminal=false\n"
      # Steam は NoDisplay と OnlyShowIn で一覧から外す。どちらも書かない。
      content.should_not contain "NoDisplay"
      content.should_not contain "OnlyShowIn"
    end

    it "説明文は英語を既定にし、日本語を言語の札つきで添える" do
      content = Frame::DesktopEntry.content("/home/deck/.local/bin/kx-notify-utils")

      content.should contain "Comment=#{Runtime::I18n::LOCALES["en"]["frame.desktop_entry.comment"]}\n"
      content.should contain "Comment[ja]=#{Runtime::I18n::LOCALES["ja"]["frame.desktop_entry.comment"]}\n"
    end

    it "Exec の % は欄の指定子として読まれないよう重ね、TryExec はそのまま書く" do
      content = Frame::DesktopEntry.content("/home/deck/100%/kx-notify-utils")

      content.should contain %(Exec="/home/deck/100%%/kx-notify-utils" start\n)
      content.should contain "TryExec=/home/deck/100%/kx-notify-utils\n"
    end

    it "引用符の中で逃がしが要る文字を含むパスは受け付けない" do
      ["/home/de\"ck/x", "/home/de`ck/x", "/home/de$ck/x", "/home/de\\ck/x", "/home/de\nck/x"].each do |path|
        expect_raises(ArgumentError) { Frame::DesktopEntry.content(path) }
      end
    end
  end

  {% unless flag?(:windows) %}
    describe ".write と .delete" do
      it "書き出し、中身が同じなら書かず、変われば書き直す" do
        with_applications do |path|
          Frame::DesktopEntry.write("/opt/a/kx-notify-utils", path).should be_true
          File.read(path).should eq Frame::DesktopEntry.content("/opt/a/kx-notify-utils")
          Frame::DesktopEntry.write("/opt/a/kx-notify-utils", path).should be_false

          Frame::DesktopEntry.write("/opt/b/kx-notify-utils", path).should be_true
          File.read(path).should contain "/opt/b/kx-notify-utils"
          # 書きかけのファイルを残さない。
          Dir.children(File.dirname(path)).should eq ["kx-notify-utils.desktop"]
        end
      end

      it "消す。無くても失敗しない" do
        with_applications do |path|
          Frame::DesktopEntry.write("/opt/a/kx-notify-utils", path)
          Frame::DesktopEntry.delete(path)
          File.exists?(path).should be_false
          Frame::DesktopEntry.delete(path)
        end
      end
    end
  {% end %}
end
