require "../spec_helper"
require "http/server"
require "file_utils"
require "../../src/frame_install/devkit_repository"
require "../../src/frame_install/ssh_repository"

# Devkit のサービスの代わりに立てる HTTP サーバー。
private class FakeDevkitService
  getter port : Int32
  getter bodies = [] of String
  property register_status = 200

  def initialize
    @server = HTTP::Server.new do |context|
      case {context.request.method, context.request.path}
      when {"GET", "/login-name"}
        context.response.print "deck\n"
      when {"POST", "/register"}
        @bodies << context.request.body.try(&.gets_to_end).to_s
        context.response.status_code = @register_status
      else
        context.response.status_code = 404
      end
    end
    @port = @server.bind_tcp("127.0.0.1", 0).port
    server = @server
    spawn { server.listen }
    Fiber.yield
  end

  def close : Nil
    @server.close
  end
end

# 引数を記録して決めた出力を返すだけの、偽のコマンド。
private def fake_command(directory : String, name : String, body : String) : String
  path = File.join(directory, name)
  File.write(path, "#!/bin/sh\n#{body}\n")
  File.chmod(path, 0o755)
  path
end

private def with_directory(&)
  directory = File.tempname("kx-frame-install")
  Dir.mkdir_p(directory)
  begin
    yield directory
  ensure
    FileUtils.rm_rf(directory)
  end
end

describe FrameInstall::HttpDevkit do
  it "ログイン名を読む" do
    service = FakeDevkitService.new
    begin
      FrameInstall::HttpDevkit.new(service.port).login_name("127.0.0.1").should eq "deck"
    ensure
      service.close
    end
  end

  it "サービスに届かなければ nil を返す" do
    server = TCPServer.new("127.0.0.1", 0)
    port = server.local_address.port
    server.close
    FrameInstall::HttpDevkit.new(port).login_name("127.0.0.1").should be_nil
  end

  it "公開鍵の後ろへ決まった文字列を付けて登録を頼む" do
    service = FakeDevkitService.new
    begin
      devkit = FrameInstall::HttpDevkit.new(service.port)
      devkit.register("127.0.0.1", "ssh-rsa AAAA comment\n").should be_true
      service.bodies.should eq ["ssh-rsa AAAA comment #{FrameInstall::MAGIC_PHRASE}\n"]
    ensure
      service.close
    end
  end

  it "断られたら false を返す" do
    service = FakeDevkitService.new
    service.register_status = 403
    begin
      FrameInstall::HttpDevkit.new(service.port).register("127.0.0.1", "ssh-rsa AAAA").should be_false
    ensure
      service.close
    end
  end
end

describe FrameInstall::LineSplitter do
  it "切れ目が行や文字の途中に来ても行を組み立てる" do
    lines = [] of String
    splitter = FrameInstall::LineSplitter.new
    bytes = "一行目\r\n二行目\n残り".to_slice
    bytes.each { |byte| splitter.feed(Bytes[byte]) { |line| lines << line } }
    lines.should eq ["一行目", "二行目"]

    splitter.finish { |line| lines << line }
    lines.should eq ["一行目", "二行目", "残り"]
  end
end

describe FrameInstall::OpenSsh do
  it "尋ねさせない設定で ssh を呼ぶ" do
    ssh = FrameInstall::OpenSsh.new(key_path: "/keys/devkit_rsa")
    arguments = ssh.arguments("frame.local", "deck", "true")
    arguments.first(2).should eq ["-i", "/keys/devkit_rsa"]
    arguments.should contain("BatchMode=yes")
    arguments.should contain("IdentitiesOnly=yes")
    arguments.should contain("StrictHostKeyChecking=no")
    arguments.last(2).should eq ["deck@frame.local", "true"]
  end
end

# 以下は sh のスクリプトを偽のコマンドとして置く。Windows では別の確認（下）を行う。
{% unless flag?(:windows) %}
  describe FrameInstall::PipeProcessRunner do
    it "出力を 1 行ずつ渡し、終了コードを返す" do
      lines = [] of String
      status = FrameInstall::PipeProcessRunner.new.run("sh", ["-c", "echo one; echo two; echo err >&2; exit 3"]) do |line|
        lines << line
      end
      lines.should eq ["one", "two"]
      status.should eq 3
    end

    it "起動できなければ決めた終了コードを返す" do
      status = FrameInstall::PipeProcessRunner.new.run("kx-no-such-command", [] of String) { }
      status.should eq FrameInstall::CommandRunner::NOT_STARTED
    end
  end

  describe FrameInstall::OpenSsh do
    it "鍵の場所は SteamOS Devkit Client と同じにする" do
      path = FrameInstall::OpenSsh.default_key_path({"HOME" => "/home/user"})
      path.should eq "/home/user/.config/steamos-devkit/devkit_rsa"
    end

    it "鍵が無ければ ssh-keygen で作り、公開鍵を返す" do
      with_directory do |directory|
        key = File.join(directory, "keys", "devkit_rsa")
        # -f の次の引数を鍵のパスとして受け、秘密鍵と公開鍵を書く。
        keygen = fake_command(directory, "ssh-keygen", <<-SH)
          echo "$@" > "#{directory}/keygen-arguments"
          while [ "$1" != "-f" ]; do shift; done
          echo private > "$2"
          echo "ssh-rsa AAAA KxNotifyUtils" > "$2.pub"
          SH
        ssh = FrameInstall::OpenSsh.new(FrameInstall::PipeProcessRunner.new, key, keygen: keygen)

        ssh.public_key.should eq "ssh-rsa AAAA KxNotifyUtils"
        File.read(File.join(directory, "keygen-arguments")).should contain("-t rsa -b 2048 -N  -C KxNotifyUtils -f #{key}")
      end
    end

    it "鍵があれば作り直さない" do
      with_directory do |directory|
        key = File.join(directory, "devkit_rsa")
        File.write(key, "private")
        File.write("#{key}.pub", "ssh-rsa EXISTING official\n")
        keygen = fake_command(directory, "ssh-keygen", "exit 1")
        ssh = FrameInstall::OpenSsh.new(FrameInstall::PipeProcessRunner.new, key, keygen: keygen)

        ssh.public_key.should eq "ssh-rsa EXISTING official"
      end
    end

    it "ssh-keygen が失敗したら nil を返す" do
      with_directory do |directory|
        keygen = fake_command(directory, "ssh-keygen", "exit 1")
        ssh = FrameInstall::OpenSsh.new(FrameInstall::PipeProcessRunner.new, File.join(directory, "devkit_rsa"), keygen: keygen)
        ssh.public_key.should be_nil
      end
    end

    it "ssh の出力と終了コードを返す" do
      with_directory do |directory|
        fake = fake_command(directory, "ssh", <<-SH)
          for last; do :; done
          echo "ran: $last"
          exit 7
          SH
        ssh = FrameInstall::OpenSsh.new(FrameInstall::PipeProcessRunner.new, "/keys/devkit_rsa", ssh: fake)
        lines = [] of String
        ssh.run("frame.local", "deck", "echo hi") { |line| lines << line }.should eq 7
        lines.should eq ["ran: echo hi"]
      end
    end

    it "ssh と ssh-keygen の両方があるときだけ使える" do
      with_directory do |directory|
        fake = fake_command(directory, "ssh", "exit 0")
        FrameInstall::OpenSsh.new(ssh: fake, keygen: fake).available?.should be_true
        FrameInstall::OpenSsh.new(ssh: fake, keygen: File.join(directory, "missing")).available?.should be_false
      end
    end
  end
{% end %}

# Windows の CI で動く確認。配布物が使う経路（コンソールを出さない起動）を通す。
{% if flag?(:windows) %}
  describe FrameInstall::HiddenProcessRunner do
    it "出力を 1 行ずつ渡し、終了コードを返す" do
      lines = [] of String
      status = FrameInstall::HiddenProcessRunner.new.run("cmd.exe", ["/d", "/c", "echo one& echo two& exit 3"]) do |line|
        lines << line.strip
      end
      lines.should eq ["one", "two"]
      status.should eq 3
    end

    it "起動できなければ決めた終了コードを返す" do
      status = FrameInstall::HiddenProcessRunner.new.run("kx-no-such-command.exe", [] of String) { }
      status.should eq FrameInstall::CommandRunner::NOT_STARTED
    end
  end

  describe FrameInstall::OpenSsh do
    it "鍵の場所は SteamOS Devkit Client と同じにする" do
      path = FrameInstall::OpenSsh.default_key_path({"LOCALAPPDATA" => "C:\\Users\\user\\AppData\\Local"})
      path.should eq File.join("C:\\Users\\user\\AppData\\Local", "steamos-devkit", "steamos-devkit", "devkit_rsa")
    end

    # Windows のランナーには OpenSSH のクライアントが入っている。
    # 空のパスフレーズ（空の引数）が ssh-keygen.exe へ正しく渡ることを、実物で確かめる。
    it "本物の ssh-keygen で鍵を作り、公開鍵を返す" do
      ssh = FrameInstall::OpenSsh.new
      pending!("ssh と ssh-keygen が無い") unless ssh.available?

      with_directory do |directory|
        key = File.join(directory, "keys", "devkit_rsa")
        ssh = FrameInstall::OpenSsh.new(key_path: key)

        ssh.public_key.to_s.should start_with("ssh-rsa ")
        File.read(key).should start_with("-----BEGIN OPENSSH PRIVATE KEY-----")
      end
    end

    # 相手のいないポートへつなぎ、ssh.exe が尋ねずに接続の失敗で終わることを確かめる。
    it "つながらなければ接続の失敗の終了コードを返す" do
      ssh = FrameInstall::OpenSsh.new
      pending!("ssh と ssh-keygen が無い") unless ssh.available?

      server = TCPServer.new("127.0.0.1", 0)
      port = server.local_address.port
      server.close
      with_directory do |directory|
        ssh = FrameInstall::OpenSsh.new(key_path: File.join(directory, "devkit_rsa"), port: port)
        ssh.public_key.should_not be_nil
        ssh.run("127.0.0.1", "deck", "true") { }.should eq FrameInstall::RemoteShell::CONNECTION_FAILED
      end
    end
  end
{% end %}
