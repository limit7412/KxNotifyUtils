require "../spec_helper"
# 描いた文字を記録する Canvas（Dashboard::SettingsSpecCanvas）を借りる。
require "./settings_spec"
require "../../src/config/usecase"
require "../../src/dashboard/pc_settings"
require "../../src/dashboard/view"
require "../../src/runtime/i18n"
require "../../src/xsoverlay/models"

private def form_translate
  ->(key : String, vars : Hash(String, String)) { Runtime::I18n.t(key, vars) }
end

# 設定と、それを編集する画面の中身を組み立てる。
private def pc_form(stored : String? = nil, version = "0.7.0", hooks = Dashboard::PcSettings::Hooks.new)
  repository = Fakes::ConfigRepository.new(stored || Config::Root.default.to_json)
  config = Config::Usecase.new(repository)
  config.register_validator("sinks.xsoverlay") { |section| XSOverlay::Settings.validate(section) }
  config.load.should be_empty
  {Dashboard::PcSettings.new(config, form_translate, version, "LICENSE TEXT", hooks), config, repository}
end

private def row(form : Dashboard::PcSettings, key : String) : Dashboard::Setting
  form.tabs.flat_map(&.settings).find { |setting| setting.key == key } || raise "行が無い: #{key}"
end

private def row?(form : Dashboard::PcSettings, key : String) : Dashboard::Setting?
  form.tabs.flat_map(&.settings).find { |setting| setting.key == key }
end

# 画面を作り直してから押す。押せる行は、直前に作った画面のものに限る。
private def press(form : Dashboard::PcSettings, key : String, direction : Int32 = 0) : Nil
  form.tabs
  form.press(key, direction)
end

private def type(form : Dashboard::PcSettings, key : String, text : String) : Nil
  form.tabs
  form.input(key, text)
end

describe Dashboard::PcSettings do
  before_each { Runtime::I18n.locale = "ja" }

  it "設定ウィンドウと同じ名前のタブを同じ順に並べ、末尾に操作のタブを足す" do
    form, _, _ = pc_form
    form.tabs.map(&.label).should eq [
      "全般", "睡眠時の停止", "監視対象", "システムヘルス", "通知先", "既定の通知設定", "アプリ別ルール", "SteamVR", "情報", "操作",
    ]
  end

  it "タブの中は、設定ウィンドウと同じ枠と項目の順に並べる" do
    form, _, _ = pc_form
    tabs = form.tabs.to_h { |tab| {tab.key, tab.settings} }

    tabs["general"].map(&.key).should eq ["log_level", "language", "", "", "update.check_enabled", "update_channel"]
    tabs["sleep"].map(&.key).reject(&.empty?).should eq [
      "sleep.schedule.enabled", "sleep.schedule.start", "sleep.schedule.end",
      "sleep.manual_duration_h", "sleep.oyasumivr.enabled", "sleep.oyasumivr.poll_interval_s",
    ]
    # 監視対象は Windows の通知、外部サービスの障害、システムヘルスの順である。
    sources = tabs["sources"].map(&.key).reject(&.empty?)
    sources.first(3).should eq ["sources.windows.enabled", "sources.windows.polling_interval_ms", "open.notification_settings"]
    sources.index!("sources.service_status.enabled").should be < sources.index!("sources.system_health.enabled")
    sources.last.should eq "tab:health"
    ServiceStatus::KNOWN_SERVICES.each_key { |id| sources.should contain "sources.service_status.services.#{id}" }

    tabs["sinks"].map(&.key).reject(&.empty?).should eq [
      "sinks.xsoverlay.enabled", "sinks.xsoverlay.destination", "sinks.xsoverlay.transport", "sinks.xsoverlay.host",
      "sinks.xsoverlay.websocket_port", "sinks.xsoverlay.udp_port", "sinks.xsoverlay.frame_host",
      "sinks.xsoverlay.frame_relay_port", "sinks.xsoverlay.frame_token", "open.frame_install",
    ]
    tabs["defaults"].map(&.key).reject(&.empty?).should eq [
      "defaults.timeout_mode", "defaults.timeout", "defaults.dynamic_preset",
      "defaults.dynamic_timeout.base", "defaults.dynamic_timeout.reading_speed",
      "defaults.dynamic_timeout.min", "defaults.dynamic_timeout.max",
      "defaults.max_body_length", "defaults.title_template", "defaults.icon",
      "defaults.opacity", "defaults.volume", "defaults.sound",
    ]
    tabs["steamvr"].map(&.key).reject(&.empty?).should eq ["steamvr.register", "steamvr.unregister", "dashboard.enabled"]
    tabs["about"].map(&.key).reject(&.empty?).should eq ["open.repository", "update.check", "update.open", "update.action"]
    tabs["about"].map(&.label).should contain "LICENSE TEXT"
    # 権利表記は、中で送れる欄で出す。行として並べると、情報のタブが表記の長さだけ枚に分かれる。
    tabs["about"].find!(&.label.==("LICENSE TEXT")).kind.document?.should be_true
  end

  it "開いた直後は、保存していない変更が無い" do
    form, _, _ = pc_form
    form.tabs
    form.bar.dirty.should be_false
    form.bar.buttons.map(&.key).should eq ["action.test", Dashboard::SETTINGS_SAVE]
  end

  it "押した値は下書きへ入るだけで、保存を押したときに書いて反映する" do
    form, config, repository = pc_form
    applied = 0
    config.on_apply = ->(_root : Config::Root) { applied += 1; nil }
    saved = repository.save_count

    press(form, "update.check_enabled")
    press(form, "sleep.manual_duration_h", 1)
    press(form, "sinks.xsoverlay.destination", 1)
    row(form, "update.check_enabled").on.should be_false
    row(form, "sleep.manual_duration_h").value.should eq "9"
    row(form, "sinks.xsoverlay.destination").value.should eq Runtime::I18n.t("settings.choice.destination.pc")
    form.bar.dirty.should be_true
    config.current.update.check_enabled.should be_true
    repository.save_count.should eq saved
    applied.should eq 0

    form.press(Dashboard::SETTINGS_SAVE, 0)
    config.current.update.check_enabled.should be_false
    config.current.sleep.manual_duration_h.should eq 9
    XSOverlay::Settings.from_section(config.current.sink(XSOverlay::SINK_ID)).destination.to_s.downcase.should eq "pc"
    repository.save_count.should eq saved + 1
    applied.should eq 1
    form.tabs
    form.bar.dirty.should be_false
    form.bar.message.should eq Runtime::I18n.t("settings.dialog.saved_body")
  end

  it "キーボードで打った文字を欄へ入れる" do
    form, config, _ = pc_form
    row(form, "sinks.xsoverlay.frame_host").edit.should_not be_nil

    type(form, "sinks.xsoverlay.frame_host", " frame.local ")
    type(form, "sinks.xsoverlay.frame_token", "0123456789abcdef0123456789abcdef")
    type(form, "defaults.title_template", " {title} ")
    type(form, "sleep.schedule.start", "23:30")
    type(form, "filter.apps", "Discord\n\n  Slack  \n")
    form.press(Dashboard::SETTINGS_SAVE, 0)

    sink = XSOverlay::Settings.from_section(config.current.sink(XSOverlay::SINK_ID))
    sink.frame_host.should eq "frame.local"
    sink.frame_token.should eq "0123456789abcdef0123456789abcdef"
    # 件名のテンプレートは、前後の空白も打ったまま残す。
    config.current.defaults.title_template.should eq " {title} "
    config.current.sleep.schedule.start_time.should eq "23:30"
    config.current.filter.apps.should eq ["Discord", "Slack"]
    row(form, "filter.apps").multiline.should be_true
  end

  it "数値の行は、打った値を範囲の中へ寄せる。数でない入力は受け取らずに知らせる" do
    form, _, _ = pc_form
    type(form, "sinks.xsoverlay.websocket_port", "50000")
    row(form, "sinks.xsoverlay.websocket_port").value.should eq "50000"
    type(form, "sinks.xsoverlay.websocket_port", "999999")
    row(form, "sinks.xsoverlay.websocket_port").value.should eq "65535"
    type(form, "sinks.xsoverlay.websocket_port", "abc")
    row(form, "sinks.xsoverlay.websocket_port").value.should eq "65535"
    form.bar.message.should contain "abc"

    type(form, "defaults.opacity", "0.333")
    row(form, "defaults.opacity").value.should eq "0.33"
    press(form, "defaults.opacity", 1)
    row(form, "defaults.opacity").value.should eq "0.38"
    type(form, "defaults.volume", "7")
    row(form, "defaults.volume").value.should eq "1.00"
  end

  it "検証を通らない値は保存せず、理由を出して下書きを残す" do
    form, config, repository = pc_form
    saved = repository.save_count
    type(form, "sleep.schedule.start", "いつか")
    form.press(Dashboard::SETTINGS_SAVE, 0)

    repository.save_count.should eq saved
    config.current.sleep.schedule.start_time.should eq "01:00"
    form.bar.message.should start_with Runtime::I18n.t("settings.dialog.cannot_save")
    form.tabs
    form.bar.dirty.should be_true
    row(form, "sleep.schedule.start").value.should eq "いつか"
  end

  it "取り消すと、保存してある設定へ戻る" do
    form, _, _ = pc_form
    press(form, "update.check_enabled")
    press(form, "rule.add")
    form.press(Dashboard::SETTINGS_DISCARD, 0)

    form.tabs
    form.bar.dirty.should be_false
    row(form, "update.check_enabled").on.should be_true
  end

  it "表示時間の決め方に合わせて、使わない欄を打てなくする" do
    form, config, _ = pc_form
    press(form, "defaults.timeout_mode") if row(form, "defaults.timeout_mode").value != Runtime::I18n.t("settings.choice.timeout_mode.dynamic")
    row(form, "defaults.timeout").edit.should be_nil
    row(form, "defaults.dynamic_preset").kind.choice?.should be_true
    row(form, "defaults.dynamic_timeout.base").edit.should be_nil

    # 簡単設定を選ぶと、係数を欄へ入れる。カスタムでは打てるようになる。
    press(form, "defaults.dynamic_preset", 1)
    preset = Config::DynamicTimeout.preset("long").not_nil!
    row(form, "defaults.dynamic_timeout.max").value.should eq preset.max.to_s
    until row(form, "defaults.dynamic_preset").value == Runtime::I18n.t("settings.choice.dynamic_preset.custom")
      press(form, "defaults.dynamic_preset", 1)
    end
    row(form, "defaults.dynamic_timeout.base").edit.should_not be_nil
    type(form, "defaults.dynamic_timeout.base", "2.5")
    type(form, "defaults.dynamic_timeout.base", "多め")
    row(form, "defaults.dynamic_timeout.base").value.should eq "2.5"

    press(form, "defaults.timeout_mode")
    row(form, "defaults.timeout").edit.should_not be_nil
    row(form, "defaults.dynamic_preset").kind.text?.should be_true
    form.press(Dashboard::SETTINGS_SAVE, 0)
    config.current.defaults.timeout_mode.fixed?.should be_true
    config.current.defaults.dynamic_timeout.base.should eq 2.5
  end

  it "ルールを足し、条件と上書きを入れ、並べ替え、消す" do
    hooks = Dashboard::PcSettings::Hooks.new
    hooks.observed_apps = -> { {"Discord" => "Discord", "Slack" => "Slack"} }
    form, config, _ = pc_form(hooks: hooks)
    row(form, "rule.remove").on.should be_false
    row?(form, "rule.match_app_id").should be_nil

    press(form, "rule.add")
    type(form, "rule.match_app_id", " VRChat ")
    # 上書きを入れると、既定の通知設定のいまの値から始まる。
    row(form, "rule.icon").on.should be_false
    row(form, "rule.icon").edit.should be_nil
    press(form, "rule.icon")
    row(form, "rule.icon").value.should eq config.current.defaults.icon
    type(form, "rule.icon", "warning")
    press(form, "rule.timeout")
    type(form, "rule.timeout", "長く")
    form.bar.message.should contain "長く"
    type(form, "rule.timeout", "4.5")
    press(form, "rule.dynamic_timeout.max")
    type(form, "rule.dynamic_timeout.max", "20")

    press(form, "rule.add")
    press(form, "rule.observed", 1)
    press(form, "rule.apply_observed")
    row(form, "rule.match_app_id").value.should eq "Slack"
    press(form, "rule.move_up")
    row(form, "rule.select").value.should contain "1 / 2"
    form.press(Dashboard::SETTINGS_SAVE, 0)

    rules = config.current.rules
    rules.map(&.match_app_id).should eq ["Slack", "VRChat"]
    rules[1].icon.should eq "warning"
    rules[1].timeout.should eq 4.5
    rules[1].dynamic_timeout.not_nil!.max.should eq 20.0
    rules[1].dynamic_timeout.not_nil!.base.should be_nil
    rules[1].sound.should be_nil

    press(form, "rule.select", 1)
    press(form, "rule.icon")
    row(form, "rule.icon").on.should be_false
    press(form, "rule.select", -1)
    press(form, "rule.remove")
    form.press(Dashboard::SETTINGS_SAVE, 0)
    config.current.rules.map(&.match_app_id).should eq ["VRChat"]
    config.current.rules[0].icon.should be_nil
  end

  it "システムヘルスは、出す規則を選んで編集する。有効と無効は 2 つのタブで同じ値である" do
    form, config, _ = pc_form
    definition = SystemHealth::RULES.find!(&.threshold_adjustable?)
    key = "health.#{definition.id}"
    row?(form, "#{key}.enabled").should be_nil

    until row?(form, "#{key}.enabled")
      press(form, "health.page", 1)
    end
    form.bar.dirty.should be_false
    type(form, "#{key}.threshold", "12.5")
    type(form, "#{key}.threshold", "高め")
    row(form, "#{key}.threshold").value.should eq "12.5"
    # 解除のしきい値は、空にすると既定へ戻る。
    type(form, "#{key}.clear_threshold", "")
    press(form, "#{key}.for_s", 1)

    press(form, Dashboard::PcSettings::HEALTH_ENABLED_KEY)
    form.tabs.count { |tab| tab.settings.any? { |setting| setting.key == Dashboard::PcSettings::HEALTH_ENABLED_KEY } }.should eq 2
    form.press(Dashboard::SETTINGS_SAVE, 0)

    health = SystemHealth::Settings.from_section(config.current.source(SystemHealth::SOURCE_ID))
    health.alerts[definition.id].threshold.should eq 12.5
    health.alerts[definition.id].for_s.should eq definition.for_s + 1
  end

  it "外で変わった設定は、編集していなければそのまま映し、編集中なら知らせるだけにする" do
    form, config, _ = pc_form
    form.tabs
    config.save(config.current.dup_snapshot.tap { |root| root.sleep.manual_duration_h = 3 }).should be_empty
    row(form, "sleep.manual_duration_h").value.should eq "3"
    form.bar.dirty.should be_false

    press(form, "update.check_enabled")
    config.save(config.current.dup_snapshot.tap { |root| root.sleep.manual_duration_h = 5 }).should be_empty
    row(form, "sleep.manual_duration_h").value.should eq "3"
    row(form, "update.check_enabled").on.should be_false
    form.bar.message.should eq Runtime::I18n.t("settings.external_change")
  end

  it "押した値を元へ戻したあとは、外で変わった設定をそのまま映す" do
    form, config, _ = pc_form
    press(form, "update.check_enabled")
    press(form, "update.check_enabled")
    form.tabs
    form.bar.dirty.should be_false

    # アプリが書く記録が変わっただけでは、編集中とは見なさない。
    config.record(&.with_update_notified("v9.9.9")).should be_true
    config.save(config.current.dup_snapshot.tap { |root| root.sleep.manual_duration_h = 5 }).should be_empty
    row(form, "sleep.manual_duration_h").value.should eq "5"
    form.bar.dirty.should be_false
    form.bar.message.should be_empty
  end

  it "設定ファイルへ書けなかったら、理由を出して下書きを残す" do
    form, config, repository = pc_form
    press(form, "update.check_enabled")
    repository.unwritable = true
    form.press(Dashboard::SETTINGS_SAVE, 0)

    form.bar.message.should start_with Runtime::I18n.t("settings.dialog.cannot_save")
    config.current.update.check_enabled.should be_true
    form.tabs
    form.bar.dirty.should be_true
    row(form, "update.check_enabled").on.should be_false

    repository.unwritable = false
    form.press(Dashboard::SETTINGS_SAVE, 0)
    config.current.update.check_enabled.should be_false
  end

  it "アプリが書く記録（SteamVR の登録、知らせ済みの版）は、古い下書きで上書きしない" do
    form, config, _ = pc_form
    press(form, "update.check_enabled")
    config.record(&.with_steamvr(true, "C:/app.exe")).should be_true
    config.record(&.with_update_notified("v9.9.9")).should be_true
    form.tabs
    form.press(Dashboard::SETTINGS_SAVE, 0)

    config.current.steamvr.auto_launch_registered.should be_true
    config.current.update.notified_version.should eq "v9.9.9"
    config.current.update.check_enabled.should be_false
  end

  it "更新の適用中は保存しない" do
    hooks = Dashboard::PcSettings::Hooks.new
    hooks.writable = -> { false }
    form, config, repository = pc_form(hooks: hooks)
    saved = repository.save_count
    press(form, "update.check_enabled")
    form.press(Dashboard::SETTINGS_SAVE, 0)

    repository.save_count.should eq saved
    config.current.update.check_enabled.should be_true
    form.bar.message.should eq Runtime::I18n.t("dashboard.settings.pc.updating")
  end

  it "テスト通知は保存せず、編集中の既定の通知設定で送る" do
    sent = [] of Config::Resolved
    hooks = Dashboard::PcSettings::Hooks.new
    hooks.on_send_test = ->(settings : Config::Resolved) { sent << settings; nil }
    form, config, repository = pc_form(hooks: hooks)
    saved = repository.save_count
    type(form, "defaults.icon", "warning")
    form.press("action.test", 0)

    sent.map(&.icon).should eq ["warning"]
    repository.save_count.should eq saved
    config.current.defaults.icon.should_not eq "warning"

    type(form, "sleep.schedule.end", "x")
    form.press("action.test", 0)
    sent.size.should eq 1
    form.bar.message.should start_with Runtime::I18n.t("settings.dialog.cannot_send_test")
  end

  it "ボタンと操作のタブは、保存を待たずに外の処理を呼ぶ" do
    calls = [] of String
    connected = false
    relaying = true
    hooks = Dashboard::PcSettings::Hooks.new
    hooks.steamvr_connected = -> { connected }
    hooks.relaying = -> { relaying }
    hooks.update_url = -> { "https://example.invalid/release".as(String?) }
    hooks.update_action = -> { {"適用して再起動", true} }
    hooks.on_steamvr_register = -> { calls << "register"; nil }
    hooks.on_open_notification_settings = -> { calls << "notification"; nil }
    hooks.on_open_frame_install = -> { calls << "frame"; nil }
    hooks.on_open_url = ->(url : String) { calls << url; nil }
    hooks.on_toggle_pause = -> { calls << "pause"; relaying = !relaying; nil }
    hooks.on_toggle_sleep = -> { calls << "sleep"; nil }
    hooks.on_update_check = -> { calls << "check"; nil }
    hooks.on_update_action = -> { calls << "update"; nil }
    form, _, _ = pc_form(hooks: hooks)

    # SteamVR につながっていない間は、登録のボタンを押せない。
    row(form, "steamvr.register").on.should be_false
    press(form, "steamvr.register")
    calls.should be_empty
    connected = true
    press(form, "steamvr.register")

    press(form, "open.notification_settings")
    press(form, "open.frame_install")
    # インストールの画面は VR の中に出ない。デスクトップに開いたことを下の帯で知らせる。
    form.bar.message.should eq Runtime::I18n.t("dashboard.settings.pc.frame_install_opened")
    press(form, "open.repository")
    press(form, "update.check")
    press(form, "update.open")
    press(form, "runtime.relaying")
    row(form, "runtime.relaying").on.should be_false
    press(form, "runtime.sleeping")
    press(form, "update.action")
    calls.should eq [
      "register", "notification", "frame", Dashboard::PcSettings::REPOSITORY_URL,
      "check", "https://example.invalid/release", "pause", "sleep", "update",
    ]
    form.tabs
    form.bar.dirty.should be_false

    # 適用は再起動を伴う。保存していない変更があれば、先に知らせて止める。
    press(form, "update.check_enabled")
    press(form, "update.action")
    calls.count("update").should eq 1
    form.bar.message.should eq Runtime::I18n.t("dashboard.settings.pc.update_unsaved")
  end

  it "取得先の切り替えは、安定版では出さない。取得先が prod でなければ出す" do
    stable, _, _ = pc_form(version: "1.0.0")
    row?(stable, "sources.service_status.feed_environment").should be_nil
    test, _, _ = pc_form(version: "1.0.0-test1")
    row?(test, "sources.service_status.feed_environment").should_not be_nil

    root = Config::Root.default
    status = ServiceStatus::Settings.from_section(root.source(ServiceStatus::SOURCE_ID))
    status.select_feed_environment("dev")
    root.sources[ServiceStatus::SOURCE_ID] = JSON.parse(status.to_json)
    moved, config, _ = pc_form(stored: root.to_json, version: "1.0.0")
    row?(moved, "sources.service_status.feed_environment").should_not be_nil
    press(moved, "sources.service_status.feed_environment", -1)
    moved.press(Dashboard::SETTINGS_SAVE, 0)
    ServiceStatus::Settings.from_section(config.current.source(ServiceStatus::SOURCE_ID)).feed_environment.should eq "prod"
  end

  it "どのタブの行も、どこかの枚に出て押せる" do
    form, _, _ = pc_form
    press(form, "rule.add")
    view = Dashboard::View.new(form_translate)
    snapshot = Dashboard::Snapshot.new(
      version: "1", cards: [] of Dashboard::Card, note: "", rows: [] of Dashboard::Row,
      settings: form.tabs, settings_bar: form.bar)
    snapshot.settings.each do |tab|
      actions = [] of String
      view.sheet_count(Dashboard::SettingsSpecCanvas.new, snapshot, tab.key).times do |index|
        view.render(Dashboard::SettingsSpecCanvas.new, snapshot, Dashboard::Page::Settings, tab.key, index).each do |hit|
          (hit.y >= 0 && hit.y + hit.h <= Dashboard::View::HEIGHT).should be_true
          actions << hit.action
        end
      end
      tab.settings.each do |setting|
        next if setting.kind.heading? || setting.kind.note? || setting.kind.document?
        next if setting.kind.button? && !setting.on
        next if setting.kind.text? && setting.edit.nil?
        reachable = actions.any? do |action|
          action == setting.key || action == "edit:#{setting.key}" || action.starts_with?("set:#{setting.key}:")
        end
        reachable.should be_true
      end
    end
  end

  it "どの言語にも、タブ、行、ボタンの文言がある" do
    Runtime::I18n::LOCALES.each_key do |code|
      Runtime::I18n.locale = code
      form, _, _ = pc_form
      press(form, "rule.add")
      SystemHealth::RULES.size.succ.times do
        tabs = form.tabs
        texts = tabs.map(&.label) + tabs.flat_map(&.settings).flat_map { |setting| [setting.label, setting.value] }
        texts += form.bar.buttons.map(&.label)
        texts.each do |text|
          text.should_not start_with("dashboard.")
          text.should_not start_with("settings.")
          text.should_not start_with("tray.")
        end
        form.press("health.page", 1)
      end
      %w[unsaved_close more_errors not_integer not_number pc.updating pc.test_sent pc.update_unsaved frame.conflict frame.write_failed].each do |key|
        Runtime::I18n.t("dashboard.settings.#{key}").should_not start_with("dashboard.")
      end
    end
    Runtime::I18n.locale = "ja"
  end
end
