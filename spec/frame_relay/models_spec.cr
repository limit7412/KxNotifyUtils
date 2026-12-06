require "../spec_helper"
require "../../src/frame_relay/models"

describe FrameRelay::Token do
  it "生成したトークンは形式を満たし、毎回違う" do
    first = FrameRelay::Token.generate
    second = FrameRelay::Token.generate

    FrameRelay::Token.valid?(first).should be_true
    first.should_not eq second
  end

  it "短いものと、URL の区切りを含むものは受け付けない" do
    FrameRelay::Token.valid?("short").should be_false
    FrameRelay::Token.valid?("0123456789abcdef&x=1").should be_false
    FrameRelay::Token.valid?("0123456789abcdef 0").should be_false
  end

  it "一致するトークンだけを通す" do
    FrameRelay::Token.match?("0123456789abcdef", "0123456789abcdef").should be_true
    FrameRelay::Token.match?("0123456789abcdef", "0123456789abcdeX").should be_false
    FrameRelay::Token.match?("0123456789abcdef", nil).should be_false
  end

  it "トークンが設定されていなければ、空のトークンも通さない" do
    FrameRelay::Token.match?("", "").should be_false
    FrameRelay::Token.match?("", nil).should be_false
  end

  it "PC 版の設定の検証と同じ形式を受け付ける" do
    XSOverlay::Settings::TOKEN_PATTERN.source.should eq FrameRelay::Token::PATTERN.source
  end
end

describe FrameRelay::Filter do
  it "通知と、プラットフォームの問い合わせを通す" do
    FrameRelay::Filter.allowed?(%({"command": "SendNotification", "jsonData": "{}"})).should be_true
    FrameRelay::Filter.allowed?(%({"command": "RequestPlatformInformation"})).should be_true
  end

  it "それ以外のコマンドは通さない" do
    FrameRelay::Filter.allowed?(%({"command": "SetOverlayOpacity", "jsonData": "{}"})).should be_false
    FrameRelay::Filter.allowed?(%({"command": "sendnotification"})).should be_false
  end

  it "JSON でないものと、command を持たないものは通さない" do
    FrameRelay::Filter.allowed?("not json").should be_false
    FrameRelay::Filter.allowed?(%({"jsonData": "{}"})).should be_false
    FrameRelay::Filter.allowed?(%(["SendNotification"])).should be_false
  end

  it "上限を超える大きさのものは通さない" do
    padding = "a" * FrameRelay::MAX_MESSAGE_BYTES
    FrameRelay::Filter.allowed?(%({"command": "SendNotification", "jsonData": "#{padding}"})).should be_false
  end
end

describe FrameRelay::Hello do
  it "エンベロープに包んだものを読み戻せる" do
    hello = FrameRelay::Hello.parse?(FrameRelay::Hello.new("1.2.3").to_envelope)

    hello.should_not be_nil
    hello.try(&.version).should eq "1.2.3"
    hello.try(&.protocol).should eq FrameRelay::PROTOCOL
  end

  it "挨拶でないメッセージは読まない" do
    FrameRelay::Hello.parse?(%({"command": "SendNotification", "jsonData": "{}"})).should be_nil
    FrameRelay::Hello.parse?("not json").should be_nil
  end

  it "XSOverlay へ渡すコマンドには含めない" do
    FrameRelay::Filter.allowed?(FrameRelay::Hello.new("1.2.3").to_envelope).should be_false
  end
end

describe "FrameRelay::Filter.notification_title" do
  it "通知のメッセージから件名を読む" do
    data = {"title" => "Discord: 新着", "content" => "本文"}.to_json
    text = {"sender" => "KxNotifyUtils", "target" => "xsoverlay", "command" => "SendNotification", "jsonData" => data}.to_json
    FrameRelay::Filter.notification_title(text).should eq "Discord: 新着"
  end

  it "通知でないものと、読めないものは nil を返す" do
    other = {"command" => "RequestPlatformInformation", "jsonData" => ""}.to_json
    FrameRelay::Filter.notification_title(other).should be_nil
    FrameRelay::Filter.notification_title("not json").should be_nil
    broken = {"command" => "SendNotification", "jsonData" => "{"}.to_json
    FrameRelay::Filter.notification_title(broken).should be_nil
    missing = {"command" => "SendNotification"}.to_json
    FrameRelay::Filter.notification_title(missing).should be_nil
  end

  it "通知の件名の頭へ印を足し、ほかの項目は変えない" do
    data = {"title" => "Discord: 新着", "content" => "本文", "timeout" => 6.5, "icon" => "default"}.to_json
    text = {"sender" => "KxNotifyUtils", "target" => "xsoverlay", "command" => "SendNotification", "jsonData" => data, "rawData" => nil}.to_json

    marked = JSON.parse(FrameRelay::Filter.with_title_prefix(text, "PC: "))
    marked["sender"].as_s.should eq "KxNotifyUtils"
    marked["target"].as_s.should eq "xsoverlay"
    marked["rawData"].raw.should be_nil
    inner = JSON.parse(marked["jsonData"].as_s)
    inner["title"].as_s.should eq "PC: Discord: 新着"
    inner["content"].as_s.should eq "本文"
    inner["timeout"].as_f.should eq 6.5
    inner["icon"].as_s.should eq "default"
  end

  it "印が空のときと、通知でないもの、読めないものは、そのまま返す" do
    data = {"title" => "件名"}.to_json
    text = {"command" => "SendNotification", "jsonData" => data}.to_json
    FrameRelay::Filter.with_title_prefix(text, "").should eq text

    other = {"command" => "RequestPlatformInformation", "jsonData" => ""}.to_json
    FrameRelay::Filter.with_title_prefix(other, "PC: ").should eq other
    FrameRelay::Filter.with_title_prefix("not json", "PC: ").should eq "not json"
    broken = {"command" => "SendNotification", "jsonData" => "{"}.to_json
    FrameRelay::Filter.with_title_prefix(broken, "PC: ").should eq broken
    missing = {"command" => "SendNotification"}.to_json
    FrameRelay::Filter.with_title_prefix(missing, "PC: ").should eq missing
  end
end
