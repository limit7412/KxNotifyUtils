require "../spec_helper"
require "../../src/frame_install/usecase"

private USECASE_TOKEN = "0123456789abcdef0123456789abcdef"

private class FakeDevkit < FrameInstall::Devkit
  property user : String? = "deck"
  property? approve : Bool = true
  getter registered = [] of String
  # 登録が通ったときに呼ぶ。ssh で入れるようになったことを偽のシェルへ伝える。
  property on_registered : -> Nil = -> { }

  def login_name(host : String) : String?
    @user
  end

  def register(host : String, public_key : String) : Bool
    @registered << public_key
    @on_registered.call if approve?
    approve?
  end
end

private class FakeShell < FrameInstall::RemoteShell
  property? available : Bool = true
  property key : String? = "ssh-rsa AAAA test"
  # 鍵が Frame に登録されているか。されていなければ ssh は接続の失敗で終わる。
  property? authorized : Bool = true
  # 登録のあとも入れない状況を作る。
  property? broken : Bool = false
  property status : Int32 = 0
  property output = [] of String
  getter commands = [] of String

  def public_key : String?
    @key
  end

  def run(host : String, user : String, command : String, & : String ->) : Int32
    @commands << "#{user}@#{host} #{command}"
    return CONNECTION_FAILED if broken? || !authorized?
    return 0 if command == "true"

    @output.each { |line| yield line }
    @status
  end
end

private def install_with(devkit, shell, host = "frame.local", token = USECASE_TOKEN, version = "0.6.2")
  events = [] of FrameInstall::Event
  usecase = FrameInstall::Usecase.new(devkit, shell, version)
  result = usecase.install(host, token) { |event| events << event }
  {result, events}
end

describe FrameInstall::Usecase do
  describe "#install" do
    it "ペアリング済みなら登録を頼まずに get.sh を流す" do
      devkit = FakeDevkit.new
      shell = FakeShell.new
      shell.output = ["==> 入れ終わった"]

      result, events = install_with(devkit, shell)

      result.should eq FrameInstall::Installed.new(USECASE_TOKEN, "frame.local")
      devkit.registered.should be_empty
      shell.commands.size.should eq 2
      shell.commands.last.should start_with("deck@frame.local ")
      shell.commands.last.should contain("--version 0.6.2 --token #{USECASE_TOKEN}")
      events.should eq [
        FrameInstall::Started.new(FrameInstall::Step::Find),
        FrameInstall::Finished.new(FrameInstall::Step::Find),
        FrameInstall::Started.new(FrameInstall::Step::Pair),
        FrameInstall::Finished.new(FrameInstall::Step::Pair),
        FrameInstall::Started.new(FrameInstall::Step::Install),
        FrameInstall::Output.new("==> 入れ終わった"),
        FrameInstall::Finished.new(FrameInstall::Step::Install),
      ]
    end

    it "鍵で入れなければ登録を頼み、承認されたら続ける" do
      devkit = FakeDevkit.new
      shell = FakeShell.new
      shell.authorized = false
      devkit.on_registered = -> { shell.authorized = true; nil }

      result, _ = install_with(devkit, shell)

      result.should be_a FrameInstall::Installed
      devkit.registered.should eq ["ssh-rsa AAAA test"]
    end

    it "トークンが空なら新しく作って渡す" do
      shell = FakeShell.new
      result, _ = install_with(FakeDevkit.new, shell, token: "")

      installed = result.as(FrameInstall::Installed)
      FrameRelay::Token.valid?(installed.token).should be_true
      shell.commands.last.should contain("--token #{installed.token}")
    end

    it "ホストの形が正しくなければ何も呼ばない" do
      shell = FakeShell.new
      ["", "-oProxyCommand=calc", "frame.local; reboot", "a b"].each do |host|
        result, _ = install_with(FakeDevkit.new, shell, host: host)
        result.should eq FrameInstall::Failed.new(FrameInstall::Step::Find, FrameInstall::Failure::InvalidHost)
      end
      shell.commands.should be_empty
    end

    it "ssh が無ければそこで止める" do
      shell = FakeShell.new
      shell.available = false
      result, _ = install_with(FakeDevkit.new, shell)
      result.should eq FrameInstall::Failed.new(FrameInstall::Step::Find, FrameInstall::Failure::NoSshClient)
    end

    it "Devkit のサービスに届かなければそこで止める" do
      devkit = FakeDevkit.new
      devkit.user = nil
      result, events = install_with(devkit, FakeShell.new)
      result.should eq FrameInstall::Failed.new(FrameInstall::Step::Find, FrameInstall::Failure::NoDevkitService)
      events.should eq [FrameInstall::Started.new(FrameInstall::Step::Find)]
    end

    # ログイン名は ssh の引数へ入る。サービスを装った相手が返す値をそのまま使わない。
    it "ログイン名の形が正しくなければ使わない" do
      devkit = FakeDevkit.new
      devkit.user = "-oProxyCommand=calc"
      shell = FakeShell.new
      result, _ = install_with(devkit, shell)
      result.should eq FrameInstall::Failed.new(FrameInstall::Step::Find, FrameInstall::Failure::NoDevkitService)
      shell.commands.should be_empty
    end

    it "鍵を作れなければペアリングの失敗にする" do
      shell = FakeShell.new
      shell.key = nil
      result, _ = install_with(FakeDevkit.new, shell)
      result.should eq FrameInstall::Failed.new(FrameInstall::Step::Pair, FrameInstall::Failure::KeyUnavailable)
    end

    it "承認されなければペアリングの失敗にする" do
      devkit = FakeDevkit.new
      devkit.approve = false
      shell = FakeShell.new
      shell.authorized = false
      result, _ = install_with(devkit, shell)
      result.should eq FrameInstall::Failed.new(FrameInstall::Step::Pair, FrameInstall::Failure::PairingRefused)
    end

    it "登録が通っても入れなければ接続の失敗にする" do
      shell = FakeShell.new
      shell.broken = true
      result, _ = install_with(FakeDevkit.new, shell)
      result.should eq FrameInstall::Failed.new(FrameInstall::Step::Pair, FrameInstall::Failure::SshUnavailable)
    end

    it "get.sh が失敗したらインストールの失敗にする" do
      shell = FakeShell.new
      shell.status = 1
      shell.output = ["エラー: 取れなかった"]
      result, events = install_with(FakeDevkit.new, shell)
      result.should eq FrameInstall::Failed.new(FrameInstall::Step::Install, FrameInstall::Failure::InstallFailed)
      events.last.should eq FrameInstall::Output.new("エラー: 取れなかった")
    end

    it "途中で接続が切れたら接続の失敗にする" do
      shell = FakeShell.new
      shell.status = FrameInstall::RemoteShell::CONNECTION_FAILED
      result, _ = install_with(FakeDevkit.new, shell)
      result.should eq FrameInstall::Failed.new(FrameInstall::Step::Install, FrameInstall::Failure::SshUnavailable)
    end
  end

  describe "#uninstall" do
    it "ユニットと実行ファイルを消すコマンドを流す" do
      shell = FakeShell.new
      usecase = FrameInstall::Usecase.new(FakeDevkit.new, shell, "0.6.2")
      usecase.uninstall("frame.local") { }.should be_nil
      shell.commands.last.should eq "deck@frame.local #{FrameInstall::Script.uninstall}"
    end

    it "失敗したら消す操作の失敗にする" do
      shell = FakeShell.new
      shell.status = 3
      usecase = FrameInstall::Usecase.new(FakeDevkit.new, shell, "0.6.2")
      usecase.uninstall("frame.local") { }.should eq(
        FrameInstall::Failed.new(FrameInstall::Step::Install, FrameInstall::Failure::UninstallFailed))
    end
  end
end
