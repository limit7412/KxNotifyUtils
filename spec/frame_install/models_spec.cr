require "../spec_helper"
require "../../src/frame_install/models"

private INSTALL_TOKEN = "0123456789abcdef0123456789abcdef"

describe FrameInstall::Script do
  describe ".install" do
    it "リリースの版では同じ版を指定して get.sh を流す" do
      script = FrameInstall::Script.install("0.6.2", INSTALL_TOKEN)
      script.should contain("curl -fsSL #{FrameInstall::GET_URL} | bash -s -- --version 0.6.2 --token #{INSTALL_TOKEN}")
    end

    it "プレリリースの版もそのまま指定する" do
      FrameInstall::Script.install("0.6.3-test2", INSTALL_TOKEN).should contain("--version 0.6.3-test2 ")
    end

    it "開発ビルドではプレリリースも含めて最も新しい版を入れる" do
      script = FrameInstall::Script.install("0.1.0-dev", INSTALL_TOKEN)
      script.should contain("--prerelease --token")
      script.should_not contain("--version")
    end

    it "版に使えない文字があれば、版を埋めずにプレリリースを選ぶ" do
      script = FrameInstall::Script.install("1.0; rm -rf ~", INSTALL_TOKEN)
      script.should_not contain("rm -rf")
      script.should contain("--prerelease")
    end

    # curl が失敗しても bash が成功で終わると、入っていないのに入れ終えたことになる。
    it "pipefail を付ける" do
      FrameInstall::Script.install("0.6.2", INSTALL_TOKEN).should contain("set -o pipefail;")
    end

    it "形の正しくないトークンは埋めない" do
      expect_raises(ArgumentError) { FrameInstall::Script.install("0.6.2", "short") }
      expect_raises(ArgumentError) { FrameInstall::Script.install("0.6.2", "#{INSTALL_TOKEN}; reboot") }
    end

    # コマンドは PC の Windows のコマンドラインと Frame の bash の両方を通る。
    it "二重引用符を含まない" do
      FrameInstall::Script.install("0.6.2", INSTALL_TOKEN).should_not contain('"')
      FrameInstall::Script.uninstall.should_not contain('"')
    end
  end

  describe ".uninstall" do
    it "ユニットを消してから実行ファイルを消す" do
      FrameInstall::Script.uninstall.should contain(
        "~/.local/bin/kx-notify-utils uninstall && rm -f ~/.local/bin/kx-notify-utils")
    end
  end

  describe ".one_liner" do
    it "トークンがあれば付ける" do
      FrameInstall::Script.one_liner(INSTALL_TOKEN).should eq(
        "curl -fsSL #{FrameInstall::GET_URL} | bash -s -- --token #{INSTALL_TOKEN}")
    end

    it "トークンが無ければ付けない" do
      FrameInstall::Script.one_liner("").should eq("curl -fsSL #{FrameInstall::GET_URL} | bash")
    end
  end
end
