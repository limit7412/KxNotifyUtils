require "../spec_helper"
require "../../src/frame/locale"

# SteamOS の registry.vdf を模したもの。Steam が書く形のとおり、字下げはタブである。
private def registry_vdf(language : String) : String
  <<-VDF
  "Registry"
  {
  \t"HKLM"
  \t{
  \t\t"Software"
  \t\t{
  \t\t\t"Valve"
  \t\t\t{
  \t\t\t\t"Steam"
  \t\t\t\t{
  \t\t\t\t\t"language"\t\t"english"
  \t\t\t\t}
  \t\t\t}
  \t\t}
  \t}
  \t"HKCU"
  \t{
  \t\t"Software"
  \t\t{
  \t\t\t"Valve"
  \t\t\t{
  \t\t\t\t"Steam"
  \t\t\t\t{
  \t\t\t\t\t"AutoLoginUser"\t\t"deck"
  \t\t\t\t\t"Apps"
  \t\t\t\t\t{
  \t\t\t\t\t\t"language"\t\t"schinese"
  \t\t\t\t\t}
  \t\t\t\t\t"language"\t\t"#{language}"
  \t\t\t\t}
  \t\t\t}
  \t\t}
  \t}
  }
  VDF
end

private def with_locale_registry(content : String?, &)
  directory = File.join(Dir.tempdir, "kxnotifyutils-locale-#{Random::Secure.hex(6)}")
  begin
    path = File.join(directory, ".steam", "registry.vdf")
    if content
      Dir.mkdir_p(File.dirname(path))
      File.write(path, content)
    end
    yield directory, path
  ensure
    FileUtils.rm_rf(directory)
  end
end

describe Frame::Locale do
  describe ".resolve" do
    it "ja と en はそのまま使う" do
      Frame::Locale.resolve("ja", {"LANG" => "en_US.UTF-8"}, "english").should eq "ja"
      Frame::Locale.resolve("en", {"LANG" => "ja_JP.UTF-8"}, "japanese").should eq "en"
    end

    it "auto で Steam が japanese なら、環境変数が英語でも日本語にする" do
      Frame::Locale.resolve("auto", {"LANG" => "en_US.UTF-8"}, "japanese").should eq "ja"
    end

    it "auto で Steam が japanese 以外なら、環境変数が日本語でも英語にする" do
      Frame::Locale.resolve("auto", {"LANG" => "ja_JP.UTF-8"}, "english").should eq "en"
      Frame::Locale.resolve("auto", {"LANG" => "ja_JP.UTF-8"}, "german").should eq "en"
    end

    it "auto で Steam の表示言語が分からなければ、環境変数に従う" do
      Frame::Locale.resolve("auto", {"LANG" => "ja_JP.UTF-8"}, nil).should eq "ja"
      Frame::Locale.resolve("auto", {"LANG" => "ja_JP.UTF-8"}, "").should eq "ja"
      Frame::Locale.resolve("auto", {"LANG" => "en_US.UTF-8"}, nil).should eq "en"
      Frame::Locale.resolve("auto", {} of String => String, nil).should eq "en"
    end

    it "環境変数は LC_ALL、LC_MESSAGES、LANG の順に見る" do
      env = {"LC_ALL" => "ja_JP.UTF-8", "LC_MESSAGES" => "en_US.UTF-8", "LANG" => "en_US.UTF-8"}
      Frame::Locale.resolve("auto", env, nil).should eq "ja"
      env = {"LC_ALL" => "", "LC_MESSAGES" => "en_US.UTF-8", "LANG" => "ja_JP.UTF-8"}
      Frame::Locale.resolve("auto", env, nil).should eq "en"
    end
  end

  describe ".steam_language" do
    it "HKCU の Software/Valve/Steam/language を読む" do
      Frame::Locale.steam_language(registry_vdf("japanese")).should eq "japanese"
    end

    it "HKCU の値を、並び順に依らず HKLM の値より優先する" do
      vdf = %("Registry" { "HKCU" { "Software" { "Valve" { "Steam" { "language" "japanese" } } } } "HKLM" { "Software" { "Valve" { "Steam" { "language" "english" } } } } })
      Frame::Locale.steam_language(vdf).should eq "japanese"
    end

    it "HKCU に無ければ、ほかの場所の値を使う" do
      vdf = %("Registry" { "HKLM" { "Software" { "Valve" { "Steam" { "language" "japanese" } } } } })
      Frame::Locale.steam_language(vdf).should eq "japanese"
    end

    it "Steam の下の別のセクションにある language は読まない" do
      vdf = %("Registry" { "HKCU" { "Software" { "Valve" { "Steam" { "Apps" { "language" "japanese" } } } } } })
      Frame::Locale.steam_language(vdf).should be_nil
    end

    it "キーの大文字と小文字を区別しない" do
      vdf = %("registry" { "hkcu" { "software" { "valve" { "steam" { "Language" "japanese" } } } } })
      Frame::Locale.steam_language(vdf).should eq "japanese"
    end

    it "引用符の中のエスケープと注釈を扱う" do
      vdf = <<-VDF
      // Steam が書いた注釈
      "Registry" { "HKCU" { "Software" { "Valve" { "Steam" {
        "Note" "a \\"quoted\\" {brace}"
        "language" "japanese"
      } } } } }
      VDF
      Frame::Locale.steam_language(vdf).should eq "japanese"
    end

    it "値が無い、または空なら nil を返す" do
      Frame::Locale.steam_language(%("Registry" { "HKCU" { "Software" { "Valve" { "Steam" { } } } } })).should be_nil
      Frame::Locale.steam_language(%("Registry" { "HKCU" { "Software" { "Valve" { "Steam" { "language" "" } } } } })).should be_nil
      Frame::Locale.steam_language("").should be_nil
    end

    it "途中で切れたファイルでも例外を投げない" do
      Frame::Locale.steam_language(%("Registry" { "HKCU" { "Software" { "Valve" { "Steam" { "language" "japa)).should be_nil
      Frame::Locale.steam_language(%("Registry" { "HKCU" })).should be_nil
    end
  end

  describe ".read_steam_language" do
    it "~/.steam/registry.vdf を読む" do
      with_locale_registry(registry_vdf("japanese")) do |home, path|
        Frame::Locale.steam_registry_path({"HOME" => home}).should eq path
        Frame::Locale.read_steam_language(path).should eq "japanese"
      end
    end

    it "ファイルが無ければ nil を返す" do
      with_locale_registry(nil) do |_home, path|
        Frame::Locale.read_steam_language(path).should be_nil
      end
      Frame::Locale.read_steam_language(nil).should be_nil
    end

    it "HOME が無ければ場所を決めない" do
      Frame::Locale.steam_registry_path({} of String => String).should be_nil
    end
  end
end
