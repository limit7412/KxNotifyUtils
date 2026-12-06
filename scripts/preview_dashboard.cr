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
# タブのアイコンは icon.png に書く。
require "file_utils"
require "../src/runtime/i18n"
require "../src/dashboard/frame_presenter"
require "../src/dashboard/icon"
require "../src/dashboard/pc_presenter"
require "../src/dashboard/view"
{% if flag?(:windows) %}
  require "../src/dashboard/gdiplus"
{% else %}
  require "../src/dashboard/cairo"
{% end %}

{% if flag?(:windows) %}
  def preview_canvas(width = Dashboard::View::WIDTH, height = Dashboard::View::HEIGHT) : Dashboard::GdiplusCanvas
    canvas = Dashboard::GdiplusCanvas.create(width, height)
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
    version: "0.7.0", xsoverlay_connected: true, relay_enabled: true, relay_port: 42071, pc_clients: 1,
    battery: Dashboard::BatteryStatus.new(64, false), suppressing: true,
    recent: [
      Dashboard::RecentEntry.new(at, "Discord: 新しいメッセージが届きました", pc),
      Dashboard::RecentEntry.new(at - 3.minutes, "VRChat: フレンドがオンラインになりました。とても長い件名は枠に収まるように末尾を切って表示します", pc),
      Dashboard::RecentEntry.new(at - 12.minutes, "Steam Frame のバッテリーが少なくなっています", frame),
    ]),
  "standalone" => Dashboard::FrameState.new(
    version: "0.7.0", xsoverlay_connected: false, relay_enabled: true, relay_port: 42071, pc_clients: 0,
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

translate = ->(key : String, vars : Hash(String, String)) { Runtime::I18n.t(key, vars) }
view = Dashboard::View.new(translate)

# 動かしている OS の描画先で 1 枚描き、PNG へ書き出す。
write = ->(snapshot : Dashboard::Snapshot, path : String) do
  canvas = preview_canvas
  view.render(canvas, snapshot)
  abort "#{path} へ書けなかった" unless canvas.write_png(path)
  puts path
end

Runtime::I18n::LOCALES.each_key do |code|
  Runtime::I18n.locale = code
  frame_presenter = Dashboard::FramePresenter.new(translate)
  pc_presenter = Dashboard::PcPresenter.new(translate)
  frame_scenes.each do |name, state|
    write.call(frame_presenter.snapshot(state), File.join(output, "#{code}-frame-#{name}.png"))
  end
  pc_scenes.each do |name, state|
    write.call(pc_presenter.snapshot(state), File.join(output, "#{code}-pc-#{name}.png"))
  end
end

# タブのアイコン。言語に依らない。
icon = preview_canvas(Dashboard::Icon::SIZE, Dashboard::Icon::SIZE)
Dashboard::Icon.render(icon)
icon_path = File.join(output, "icon.png")
abort "#{icon_path} へ書けなかった" unless icon.write_png(icon_path)
puts icon_path
