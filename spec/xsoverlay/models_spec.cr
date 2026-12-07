require "../spec_helper"

private def message(icon = nil, hints = Notify::DisplayHints.new(175.0, 1.0))
  Notify::Message.new(
    title: "Discord: 件名",
    body: "本文",
    icon: icon,
    timeout: 6.5,
    sound: "default",
    volume: 0.7,
    source_app: "KxNotifyUtils",
    hints: hints,
  )
end

describe XSOverlay::NotificationObject do
  it "中立形式のコアをワイヤ形式へ対応づける" do
    object = XSOverlay::NotificationObject.from_message(message)

    object.type.should eq 1
    object.title.should eq "Discord: 件名"
    object.content.should eq "本文"
    object.timeout.should eq 6.5
    object.audio_path.should eq "default"
    object.volume.should eq 0.7
    object.source_app.should eq "KxNotifyUtils"
  end

  it "表示ヒントの height と opacity も載せる" do
    object = XSOverlay::NotificationObject.from_message(message(hints: Notify::DisplayHints.new(210.0, 0.8)))

    object.height.should eq 210.0
    object.opacity.should eq 0.8
  end

  it "base64 のアイコンでは useBase64Icon を立てる" do
    object = XSOverlay::NotificationObject.from_message(message(icon: Notify::Icon.base64("PNG")))

    object.use_base64_icon.should be_true
    object.icon.should eq "PNG"
  end

  it "組み込みアイコンでは useBase64Icon を立てない" do
    object = XSOverlay::NotificationObject.from_message(message(icon: Notify::Icon.builtin("warning")))

    object.use_base64_icon.should be_false
    object.icon.should eq "warning"
  end

  it "JSON では XSOverlay が読むキー名を使う" do
    json = JSON.parse(XSOverlay::NotificationObject.from_message(message).to_json)

    json["audioPath"].as_s.should eq "default"
    json["useBase64Icon"].as_bool.should be_false
    json["sourceApp"].as_s.should eq "KxNotifyUtils"
  end
end

describe XSOverlay::LegacyNotificationObject do
  it "種別を messageType というキーで送る" do
    json = JSON.parse(XSOverlay::LegacyNotificationObject.from_message(message).to_json)

    json["messageType"].as_i.should eq 1
    json["type"]?.should be_nil
  end

  it "種別のほかは WebSocket の通知オブジェクトと同じ項目を持つ" do
    legacy = JSON.parse(XSOverlay::LegacyNotificationObject.from_message(message).to_json).as_h
    current = JSON.parse(XSOverlay::NotificationObject.from_message(message).to_json).as_h

    legacy.delete("messageType")
    current.delete("type")
    legacy.should eq current
  end

  it "上限に収まるなら base64 のアイコンを残す" do
    object = XSOverlay::LegacyNotificationObject.from_message(message(icon: Notify::Icon.base64("PNG")))
    json = JSON.parse(object.to_datagram(1472))

    json["useBase64Icon"].as_bool.should be_true
    json["icon"].as_s.should eq "PNG"
  end

  it "上限を超えるなら base64 のアイコンを既定のアイコンへ差し替える" do
    object = XSOverlay::LegacyNotificationObject.from_message(message(icon: Notify::Icon.base64("A" * 4000)))
    datagram = object.to_datagram(1472)
    json = JSON.parse(datagram)

    datagram.bytesize.should be <= 1472
    json["useBase64Icon"].as_bool.should be_false
    json["icon"].as_s.should eq "default"
    json["title"].as_s.should eq "Discord: 件名"
    json["content"].as_s.should eq "本文"
  end

  it "組み込みアイコンは上限を超えても差し替えない" do
    object = XSOverlay::LegacyNotificationObject.from_message(message(icon: Notify::Icon.builtin("warning")))

    JSON.parse(object.to_datagram(10))["icon"].as_s.should eq "warning"
  end
end

describe XSOverlay::Envelope do
  it "通知オブジェクトを jsonData に文字列として包む" do
    envelope = XSOverlay::Envelope.for(XSOverlay::NotificationObject.from_message(message))
    json = JSON.parse(envelope.to_json)

    json["sender"].as_s.should eq "KxNotifyUtils"
    json["target"].as_s.should eq "xsoverlay"
    json["command"].as_s.should eq "SendNotification"
    JSON.parse(json["jsonData"].as_s)["title"].as_s.should eq "Discord: 件名"
  end
end

describe XSOverlay::Settings do
  it "transport を websocket と udp で読み分ける" do
    XSOverlay::Settings.from_json(%({"transport": "websocket"})).transport.should eq XSOverlay::Transport::Websocket
    XSOverlay::Settings.from_json(%({"transport": "udp"})).transport.should eq XSOverlay::Transport::Udp
  end

  it "ポート番号が範囲外なら検証で弾く" do
    XSOverlay::Settings.validate(JSON.parse(%({"websocket_port": 0}))).should_not be_empty
    XSOverlay::Settings.validate(JSON.parse(%({"websocket_port": 42070}))).should be_empty
  end
  it "送り先とホストの既定は、Frame を使わない利用者の挙動を変えない" do
    settings = XSOverlay::Settings.new

    settings.destination.should eq XSOverlay::Destination::Auto
    settings.host.should eq "localhost"
    settings.frame_host.should eq "frame.local"
  end

  it "destination を auto と pc と frame で読み分ける" do
    XSOverlay::Settings.from_json(%({"destination": "auto"})).destination.should eq XSOverlay::Destination::Auto
    XSOverlay::Settings.from_json(%({"destination": "pc"})).destination.should eq XSOverlay::Destination::Pc
    XSOverlay::Settings.from_json(%({"destination": "frame"})).destination.should eq XSOverlay::Destination::Frame
  end

  it "ホスト名と IP アドレスを受け付ける" do
    ["localhost", "frame.local", "192.168.1.8", "my-frame", "fe80::1"].each do |host|
      XSOverlay::Settings.validate(JSON.parse({"host" => host, "frame_host" => host}.to_json)).should be_empty
    end
  end

  it "URL の区切りや空白を含むホストは検証で弾く" do
    ["", "frame.local/path", "frame local", "a?b=c", "user@host", "host\n"].each do |host|
      XSOverlay::Settings.validate(JSON.parse({"host" => host}.to_json)).should_not be_empty
      XSOverlay::Settings.validate(JSON.parse({"frame_host" => host}.to_json)).should_not be_empty
    end
  end

  it "未知の destination は検証で弾く" do
    XSOverlay::Settings.validate(JSON.parse(%({"destination": "quest"}))).should_not be_empty
  end

  it "with_host は host だけを差し替える" do
    settings = XSOverlay::Settings.from_json(%({"udp_port": 5000, "frame_host": "frame.local"}))
    copy = settings.with_host("frame.local")

    copy.host.should eq "frame.local"
    copy.udp_port.should eq 5000
    settings.host.should eq "localhost"
  end
  it "中継の共有トークンは空か、Frame 版が作る形式だけを受け付ける" do
    XSOverlay::Settings.validate(JSON.parse(%({"frame_token": ""}))).should be_empty
    XSOverlay::Settings.validate(JSON.parse(%({"frame_token": "0123456789abcdef0123456789abcdef"}))).should be_empty
    XSOverlay::Settings.validate(JSON.parse(%({"frame_token": "short"}))).should_not be_empty
    XSOverlay::Settings.validate(JSON.parse(%({"frame_token": "0123456789abcdef&client=x"}))).should_not be_empty
  end

  it "中継のポートが範囲外なら検証で弾く" do
    XSOverlay::Settings.validate(JSON.parse(%({"frame_relay_port": 0}))).should_not be_empty
    XSOverlay::Settings.validate(JSON.parse(%({"frame_relay_port": 42071}))).should be_empty
  end

  it "中継の既定のポートは、XSOverlay の使うポートから離してある" do
    XSOverlay::Settings.new.frame_relay_port.should eq XSOverlay::Settings::DEFAULT_FRAME_RELAY_PORT
    (42000..42999).includes?(XSOverlay::Settings::DEFAULT_FRAME_RELAY_PORT).should be_false
  end

  it "前の版の既定のポート（42071）は、いまの既定へ読み替える" do
    settings = XSOverlay::Settings.from_section(JSON.parse(%({"frame_relay_port": 42071})))
    settings.frame_relay_port.should eq XSOverlay::Settings::DEFAULT_FRAME_RELAY_PORT
    # 読み替えたあとに書き出すと、設定ファイルにも新しい値が残る。
    JSON.parse(settings.to_json)["frame_relay_port"].as_i.should eq XSOverlay::Settings::DEFAULT_FRAME_RELAY_PORT
  end

  it "自分で決めたポートは読み替えない" do
    XSOverlay::Settings.from_section(JSON.parse(%({"frame_relay_port": 50000}))).frame_relay_port.should eq 50000
  end
end
