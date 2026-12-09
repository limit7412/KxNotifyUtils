# ダッシュボードを、全言語ぶん PNG へ描き出す。
#
# 実機なしで、文字列が枠に収まるか、書体に字が揃っているかを確かめるために使う。
# Frame 版と PC 版の両方の場面を、動かしている OS の描画先で描く。
# Linux では Frame 版と同じ libcairo、Windows では PC 版と同じ GDI+ を使う。
# そのため、ある版の実際の見え方を確かめるには、その版の OS で動かす。
#
# Linux では手元の libcairo と fontconfig を使うため、ヘッドセットと同じ書体（Noto Sans CJK）を入れておく。
# Ubuntu なら libcairo2 と fonts-noto-cjk で入る。
#
# 使い方:
#   crystal run scripts/preview_dashboard.cr -- [出力先のディレクトリ]
#
# 出力先を省くと tmp/dashboard-preview に書く。ファイル名は <言語>-<版>-<場面>.png である。
# 設定のページは、場面の名前を settings-<タブの名前> にして書く。1 画面に収まらないタブは、2 枚目から -<何枚目か> を付ける。
# 中で送れる欄（権利表記）があるタブは、欄を途中まで送った画面と終わりまで送った画面を、-inner-mid と -inner-end を付けて書く。
# 通知の内容のページは <言語>-detail.png と <言語>-detail-long.png に書く。
# タブのアイコンは icon.png に、プレリリースの版の色のものは icon-test.png に書く。
require "file_utils"
require "../src/runtime/i18n"
require "../src/dashboard/frame_presenter"
require "../src/dashboard/icon"
require "../src/dashboard/pc_presenter"
require "../src/config/usecase"
require "../src/dashboard/pc_settings"
require "../src/frame/dashboard_settings"
require "../src/dashboard/view"
{% if flag?(:windows) %}
  require "../src/dashboard/gdiplus"
{% else %}
  require "../src/dashboard/cairo"
{% end %}

{% if flag?(:windows) %}
  def preview_canvas(width = Dashboard::View::WIDTH, height = Dashboard::View::HEIGHT) : Dashboard::GdiplusCanvas
    # 画面は実機と同じ倍率で描く。アイコンなど、ほかの大きさのものは等倍のままにする。
    scale = width == Dashboard::View::WIDTH ? Dashboard::View::PC_PIXEL_SCALE : 1
    canvas = Dashboard::GdiplusCanvas.create(width, height, scale)
    abort "GDI+ を使えなかった" unless canvas
    canvas.font_family = Runtime::I18n.t("dashboard.font_family_windows")
    canvas
  end
{% else %}
  def preview_canvas(width = Dashboard::View::WIDTH, height = Dashboard::View::HEIGHT) : Dashboard::CairoCanvas
    canvas = Dashboard::CairoCanvas.create(width, height)
    abort "libcairo を読み込めなかった" unless canvas
    canvas.font_family = Runtime::I18n.t("dashboard.font_family")
    canvas
  end
{% end %}

output = ARGV.first? || File.join("tmp", "dashboard-preview")
FileUtils.mkdir_p(output)

at = Time.local(2026, 12, 6, 21, 34, 0)
pc = Dashboard::RecentEntry::Origin::Pc
frame = Dashboard::RecentEntry::Origin::Frame

frame_scenes = {
  "connected" => Dashboard::FrameState.new(
    version: "0.7.0", xsoverlay_connected: true, notifying: Dashboard::FrameState::Notifying::Running,
    relay_enabled: true, relay_listening: true, relay_port: 24207, pc_clients: 1,
    battery: Dashboard::BatteryStatus.new(64, false), suppressing: true,
    recent: [
      Dashboard::RecentEntry.new(at, "Discord: 新しいメッセージが届きました", pc),
      Dashboard::RecentEntry.new(at - 3.minutes, "VRChat: フレンドがオンラインになりました。とても長い件名は枠に収まるように末尾を切って表示します", pc),
      Dashboard::RecentEntry.new(at - 5.minutes, "新しいメッセージ", frame, "Vesktop"),
      Dashboard::RecentEntry.new(at - 12.minutes, "残量が少なくなっています", frame, "Steam Frame のバッテリー"),
    ]),
  "standalone" => Dashboard::FrameState.new(
    version: "0.7.0", xsoverlay_connected: false, notifying: Dashboard::FrameState::Notifying::Sleeping,
    relay_enabled: false, relay_listening: false, relay_port: 24207, pc_clients: 0,
    battery: Dashboard::BatteryStatus.new(8, false), suppressing: false, recent: [] of Dashboard::RecentEntry),
}

pc_scenes = {
  "connected" => Dashboard::PcState.new(
    version: "0.7.0", sink: Dashboard::PcState::Sink::PcConnected, relay: Dashboard::PcState::Relay::Running,
    health: Dashboard::PcState::Health.new(62, 71),
    recent: [
      Dashboard::PcRecent.new(at, "Discord", "新しいメッセージが届きました", true),
      Dashboard::PcRecent.new(at - 3.minutes, "VRChat", "フレンドがオンラインになりました。とても長い件名は枠に収まるように末尾を切って表示します", true),
      Dashboard::PcRecent.new(at - 7.minutes, "Microsoft.WindowsStore_8wekyb3d8bbwe!App", "アプリの名前が長いときは、件名の欄を残して切ります", true),
      Dashboard::PcRecent.new(at - 12.minutes, "KxNotifyUtils", "GPU の温度が上限に近づいています", false),
    ]),
  "frame" => Dashboard::PcState.new(
    version: "0.7.0", sink: Dashboard::PcState::Sink::FrameRelay, relay: Dashboard::PcState::Relay::Sleeping,
    health: nil, recent: [] of Dashboard::PcRecent),
  "disconnected" => Dashboard::PcState.new(
    version: "0.7.0", sink: Dashboard::PcState::Sink::PcDisconnected, relay: Dashboard::PcState::Relay::Paused,
    health: Dashboard::PcState::Health.new(48, nil),
    recent: Array.new(8) { |index| Dashboard::PcRecent.new(at - index.minutes, "Discord", "通知 #{index + 1}", false) }),
}

# ファイルを持たない設定の置き場所。PC 版の設定画面は、設定の検証と保存を担うもの（Config::Usecase）から値を読む。
class PreviewConfigRepository < Config::Repository
  def path : String
    "(preview)"
  end

  def exists? : Bool
    false
  end

  def load : Config::Root
    Config::Root.default
  end

  def save(root : Config::Root) : Nil
  end

  def file_exists?(path : String) : Bool
    false
  end

  def png_file?(path : String) : Bool
    false
  end

  def modified_at : Time?
    nil
  end
end

translate = ->(key : String, vars : Hash(String, String)) { Runtime::I18n.t(key, vars) }
view = Dashboard::View.new(translate)

# 動かしている OS の描画先で 1 枚描き、PNG へ書き出す。
write = ->(snapshot : Dashboard::Snapshot, page : Dashboard::Page, path : String) do
  canvas = preview_canvas
  view.render(canvas, snapshot, page)
  abort "#{path} へ書けなかった" unless canvas.write_png(path)
  puts path
end

Runtime::I18n::LOCALES.each_key do |code|
  Runtime::I18n.locale = code
  frame_presenter = Dashboard::FramePresenter.new(translate)
  pc_presenter = Dashboard::PcPresenter.new(translate)
  # Frame 版も、ルールを 1 件足した状態を描く。
  frame_hooks = Frame::DashboardSettings::Hooks.new
  frame_hooks.observed_apps = -> { {"vesktop" => "Vesktop", "org.kde.kdeconnect.daemon" => "KDE Connect"} }
  frame_hooks.autostart = -> { true.as(Bool?) }
  frame_hooks.update_installed = -> { true }
  frame_hooks.update_lines = -> do
    [
      Runtime::I18n.t("dashboard.settings.frame.update_channel", {"channel" => "test"}),
      Runtime::I18n.t("dashboard.settings.frame.update_last_checked", {"time" => "2026-12-07 16:30"}),
      Runtime::I18n.t("dashboard.settings.frame.update_state", {
        "status" => Runtime::I18n.t("dashboard.settings.frame.update_check.available", {"tag" => "0.7.0-test2"}),
      }),
    ]
  end
  frame_hooks.desktop_status = -> { Runtime::I18n.t("dashboard.settings.frame.desktop_status.serving") }
  frame_config = Frame::Config.new
  frame_form = Frame::DashboardSettings.new(
    -> { frame_config }, translate, ->(_config : Frame::Config) { nil.as(String?) }, "0.7.0-test1", frame_hooks)
  frame_form.tabs
  frame_form.press("rule.add", 0)
  frame_form.tabs
  frame_form.input("rule.match_app_id", "vesktop")
  frame_settings = frame_form.tabs
  frame_bar = frame_form.bar
  # PC 版は、ルールを 1 件足し、ホスト名を打った状態を描く。ルールの行と、保存していない変更があるときの帯を確かめる。
  pc_hooks = Dashboard::PcSettings::Hooks.new
  pc_hooks.observed_apps = -> { {"Discord" => "Discord", "VRChat" => "VRChat"} }
  pc_hooks.update_action = -> { {Runtime::I18n.t("settings.about.update_download"), false} }
  %w[access_status steamvr_status oyasumivr_status system_health_status].each do |name|
    status = -> { Runtime::I18n.t("status.unknown") }
    case name
    when "access_status"    then pc_hooks.access_status = status
    when "steamvr_status"   then pc_hooks.steamvr_status = status
    when "oyasumivr_status" then pc_hooks.oyasumivr_status = status
    else                         pc_hooks.system_health_status = status
    end
  end
  pc_hooks.update_status = -> { Runtime::I18n.t("settings.about.update_unchecked") }
  pc_form = Dashboard::PcSettings.new(
    Config::Usecase.new(PreviewConfigRepository.new), translate, "0.7.0-test1",
    File.read(File.join(__DIR__, "..", "THIRD-PARTY-NOTICES.md")), pc_hooks)
  pc_form.tabs
  pc_form.press("rule.add", 0)
  pc_form.tabs
  pc_form.input("rule.match_app_id", "Discord")
  pc_form.press("rule.icon", 0)
  pc_form.input("sinks.xsoverlay.frame_host", "frame.local")
  pc_settings = pc_form.tabs
  pc_bar = pc_form.bar
  frame_scenes.each do |name, state|
    snapshot = frame_presenter.snapshot(state).copy_with(settings: frame_settings)
    write.call(snapshot, Dashboard::Page::Status, File.join(output, "#{code}-frame-#{name}.png"))
  end
  pc_scenes.each do |name, state|
    snapshot = pc_presenter.snapshot(state).copy_with(settings: pc_settings)
    write.call(snapshot, Dashboard::Page::Status, File.join(output, "#{code}-pc-#{name}.png"))
  end
  # 設定のページ。状態のページの内容には依らないので、版とタブごとに描く。
  {
    "frame" => frame_presenter.snapshot(frame_scenes["connected"]).copy_with(settings: frame_settings, settings_bar: frame_bar),
    "pc"    => pc_presenter.snapshot(pc_scenes["connected"]).copy_with(settings: pc_settings, settings_bar: pc_bar),
  }.each do |edition, snapshot|
    snapshot.settings.each do |tab|
      view.sheet_count(preview_canvas, snapshot, tab.key).times do |sheet|
        canvas = preview_canvas
        view.render(canvas, snapshot, Dashboard::Page::Settings, tab.key, sheet)
        suffix = sheet.zero? ? "" : "-#{sheet + 1}"
        path = File.join(output, "#{code}-#{edition}-settings-#{tab.key}#{suffix}.png")
        abort "#{path} へ書けなかった" unless canvas.write_png(path)
        puts path
      end
      # 中で送れる欄があるタブは、欄を送った画面も描く。
      next unless tab.settings.any?(&.kind.document?)
      {12 => "mid", 9999 => "end"}.each do |inner, name|
        canvas = preview_canvas
        sheet = view.sheet_count(preview_canvas, snapshot, tab.key) - 1
        view.render(canvas, snapshot, Dashboard::Page::Settings, tab.key, sheet, inner: inner)
        path = File.join(output, "#{code}-#{edition}-settings-#{tab.key}-inner-#{name}.png")
        abort "#{path} へ書けなかった" unless canvas.write_png(path)
        puts path
      end
    end
  end
  # 通知の内容のページ。一覧の行を押すと開く。短い本文と、枚を送る長さの本文を描く。
  {
    "detail"      => "明日の集会は 21 時からです。\nワールドはいつもの場所で、インスタンスは Friends+ で立てます。",
    "detail-long" => Array.new(24) { |index| "#{index + 1} 行目。長い本文は折り返し、1 画面に収まらなければ下のボタンで枚を送ります。" }.join("\n"),
  }.each do |name, body|
    row = Dashboard::Row.new(at, "Discord", Dashboard::Tone::Accent, "新しいメッセージが届きました", "1", body)
    snapshot = pc_presenter.snapshot(pc_scenes["connected"])
    canvas = preview_canvas
    view.render(canvas, snapshot, Dashboard::Page::Detail, detail: row)
    path = File.join(output, "#{code}-#{name}.png")
    abort "#{path} へ書けなかった" unless canvas.write_png(path)
    puts path
  end
end

# タブのアイコン。言語に依らない。プレリリースの版では地と印の色が入れ替わる。
{"icon.png" => false, "icon-test.png" => true}.each do |name, inverted|
  icon = preview_canvas(Dashboard::Icon::SIZE, Dashboard::Icon::SIZE)
  Dashboard::Icon.render(icon, inverted)
  icon_path = File.join(output, name)
  abort "#{icon_path} へ書けなかった" unless icon.write_png(icon_path)
  puts icon_path
end
