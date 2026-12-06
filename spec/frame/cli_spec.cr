require "../spec_helper"
require "../../src/frame/cli"
require "../../src/runtime/i18n"

describe Frame::CLI do
  it "引数を取らないコマンドを読む" do
    Frame::CLI.parse(["run"]).command.should eq Frame::CLI::Command::Run
    Frame::CLI.parse(["uninstall"]).command.should eq Frame::CLI::Command::Uninstall
    Frame::CLI.parse(["status"]).command.should eq Frame::CLI::Command::Status
    Frame::CLI.parse(["version"]).command.should eq Frame::CLI::Command::Version
    Frame::CLI.parse(["--version"]).command.should eq Frame::CLI::Command::Version
  end

  it "start と stop を読む" do
    Frame::CLI.parse(["start"]).command.should eq Frame::CLI::Command::Start
    Frame::CLI.parse(["stop"]).command.should eq Frame::CLI::Command::Stop
    Frame::CLI.parse(["stop", "now"]).error.should eq "frame.cli.unexpected_argument"
  end

  it "autostart は、引数が無ければ状態を見せ、on か off なら切り替える" do
    shown = Frame::CLI.parse(["autostart"])
    shown.command.should eq Frame::CLI::Command::Autostart
    shown.target.should be_nil
    shown.error.should be_nil

    Frame::CLI.parse(["autostart", "on"]).target.should eq "on"
    Frame::CLI.parse(["autostart", "off"]).target.should eq "off"
    Frame::CLI.parse(["autostart", "yes"]).error.should eq "frame.cli.autostart_usage"
    Frame::CLI.parse(["autostart", "on", "off"]).error.should eq "frame.cli.autostart_usage"
  end

  it "引数を取らないコマンドに引数が付いていれば誤りにする" do
    Frame::CLI.parse(["run", "now"]).error.should eq "frame.cli.unexpected_argument"
  end

  it "install は --token でトークンを受け取る" do
    parsed = Frame::CLI.parse(["install", "--token", "0123456789abcdef"])

    parsed.command.should eq Frame::CLI::Command::Install
    parsed.token.should eq "0123456789abcdef"
    parsed.error.should be_nil
    Frame::CLI.parse(["install"]).token.should be_nil
  end

  it "install の引数の形が違えば誤りにする" do
    Frame::CLI.parse(["install", "--token"]).error.should eq "frame.cli.install_usage"
    Frame::CLI.parse(["install", "0123456789abcdef"]).error.should eq "frame.cli.install_usage"
  end

  it "token は --reset を、update は --auto を受け取る" do
    Frame::CLI.parse(["token"]).flag.should be_false
    Frame::CLI.parse(["token", "--reset"]).flag.should be_true
    Frame::CLI.parse(["update"]).flag.should be_false
    Frame::CLI.parse(["update", "--auto"]).flag.should be_true
    Frame::CLI.parse(["token", "--auto"]).error.should eq "frame.cli.token_usage"
    Frame::CLI.parse(["update", "--reset"]).error.should eq "frame.cli.update_usage"
  end

  it "コマンドが無ければ、誤りの文を出さずに使い方を出す" do
    parsed = Frame::CLI.parse([] of String)

    parsed.command.should eq Frame::CLI::Command::Help
    parsed.error.should eq ""
  end

  it "知らないコマンドは誤りにする" do
    Frame::CLI.parse(["bogus"]).error.should eq "frame.cli.unknown_command"
  end

  it "誤りの文と使い方が辞書にある" do
    %w[frame.cli.usage frame.cli.unknown_command frame.cli.unexpected_argument
      frame.cli.install_usage frame.cli.token_usage frame.cli.update_usage].each do |key|
      Runtime::I18n::LOCALES.each_value { |table| table.has_key?(key).should be_true }
    end
  end
end
