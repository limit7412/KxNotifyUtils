# Frame 版のダッシュボードを、全言語ぶん PNG へ描き出す。
#
# 実機なしで、文字列が枠に収まるか、書体に字が揃っているかを確かめるために使う。
# 手元の libcairo と fontconfig を使うため、ヘッドセットと同じ書体（Noto Sans CJK）を入れておく。
# Ubuntu なら libcairo2 と fonts-noto-cjk で入る。
#
# 使い方:
#   crystal run scripts/preview_dashboard.cr -- [出力先のディレクトリ]
#
# 出力先を省くと tmp/dashboard-preview に書く。ファイル名は <言語>-<場面>.png である。
require "file_utils"
require "../src/runtime/i18n"
require "../src/dashboard/cairo"
require "../src/dashboard/view"

output = ARGV.first? || File.join("tmp", "dashboard-preview")
FileUtils.mkdir_p(output)

at = Time.local(2026, 12, 6, 21, 34, 0)
pc = Dashboard::RecentEntry::Origin::Pc
frame = Dashboard::RecentEntry::Origin::Frame

scenes = {
  "connected" => Dashboard::Snapshot.new(
    version: "0.7.0", xsoverlay_connected: true, relay_enabled: true, relay_port: 42071, pc_clients: 1,
    battery: Dashboard::BatteryStatus.new(64, false), suppressing: true,
    recent: [
      Dashboard::RecentEntry.new(at, "Discord: 新しいメッセージが届きました", pc),
      Dashboard::RecentEntry.new(at - 3.minutes, "VRChat: フレンドがオンラインになりました。とても長い件名は枠に収まるように末尾を切って表示します", pc),
      Dashboard::RecentEntry.new(at - 12.minutes, "Steam Frame のバッテリーが少なくなっています", frame),
    ]),
  "standalone" => Dashboard::Snapshot.new(
    version: "0.7.0", xsoverlay_connected: false, relay_enabled: true, relay_port: 42071, pc_clients: 0,
    battery: Dashboard::BatteryStatus.new(8, false), suppressing: false, recent: [] of Dashboard::RecentEntry),
}

view = Dashboard::View.new(->(key : String, vars : Hash(String, String)) { Runtime::I18n.t(key, vars) })
Runtime::I18n::LOCALES.each_key do |code|
  Runtime::I18n.locale = code
  scenes.each do |name, snapshot|
    canvas = Dashboard::CairoCanvas.create(Dashboard::View::WIDTH, Dashboard::View::HEIGHT)
    abort "libcairo を読み込めなかった" unless canvas
    canvas.font_family = Runtime::I18n.t("dashboard.font_family")
    view.render(canvas, snapshot)
    path = File.join(output, "#{code}-#{name}.png")
    abort "#{path} へ書けなかった" unless canvas.write_png(path)
    puts path
  end
end
