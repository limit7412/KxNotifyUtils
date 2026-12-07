require "../spec_helper"
require "file_utils"
require "../../src/runtime/ca_bundle"

private def with_bundle_directory(&)
  directory = File.join(Dir.tempdir, "kxnotifyutils-ca-#{Random::Secure.hex(6)}")
  Dir.mkdir_p(directory)
  begin
    yield directory
  ensure
    FileUtils.rm_rf(directory)
  end
end

private def bundle(directory : String, name : String, content = "-----BEGIN CERTIFICATE-----\n") : String
  path = File.join(directory, name)
  File.write(path, content)
  path
end

describe Runtime::CaBundle do
  it "既定の場所が無ければ、最初に見つけたファイルを SSL_CERT_FILE へ入れる" do
    with_bundle_directory do |directory|
      env = {} of String => String
      second = bundle(directory, "second.pem")
      third = bundle(directory, "third.pem")

      chosen = Runtime::CaBundle.configure(
        env, File.join(directory, "none.pem"), File.join(directory, "none"),
        [File.join(directory, "first.pem"), second, third])

      chosen.should eq second
      env["SSL_CERT_FILE"].should eq second
    end
  end

  it "既定のファイルがあれば何もしない" do
    with_bundle_directory do |directory|
      env = {} of String => String
      default = bundle(directory, "cert.pem")

      Runtime::CaBundle.configure(env, default, File.join(directory, "none"), [bundle(directory, "other.pem")]).should be_nil

      env.has_key?("SSL_CERT_FILE").should be_false
    end
  end

  it "既定のディレクトリに証明書があれば何もしない" do
    with_bundle_directory do |directory|
      env = {} of String => String
      certs = File.join(directory, "certs")
      Dir.mkdir_p(certs)
      bundle(certs, "0a1b2c3d.0")

      Runtime::CaBundle.configure(env, File.join(directory, "none.pem"), certs, [bundle(directory, "other.pem")]).should be_nil

      env.has_key?("SSL_CERT_FILE").should be_false
    end
  end

  it "既定のディレクトリが空なら、無いものとして扱う" do
    with_bundle_directory do |directory|
      env = {} of String => String
      certs = File.join(directory, "certs")
      Dir.mkdir_p(certs)
      other = bundle(directory, "other.pem")

      Runtime::CaBundle.configure(env, File.join(directory, "none.pem"), certs, [other]).should eq other
    end
  end

  it "利用者が SSL_CERT_FILE か SSL_CERT_DIR を決めていれば、書き換えない" do
    with_bundle_directory do |directory|
      other = bundle(directory, "other.pem")
      none = File.join(directory, "none")

      file = {"SSL_CERT_FILE" => "/somewhere/mine.pem"}
      Runtime::CaBundle.configure(file, none, none, [other]).should be_nil
      file["SSL_CERT_FILE"].should eq "/somewhere/mine.pem"

      dir = {"SSL_CERT_DIR" => "/somewhere/certs"}
      Runtime::CaBundle.configure(dir, none, none, [other]).should be_nil
      dir.has_key?("SSL_CERT_FILE").should be_false
    end
  end

  it "空のファイルは候補にしない" do
    with_bundle_directory do |directory|
      env = {} of String => String
      empty = bundle(directory, "empty.pem", "")
      none = File.join(directory, "none")

      Runtime::CaBundle.configure(env, none, none, [empty]).should be_nil
      env.has_key?("SSL_CERT_FILE").should be_false
    end
  end

  it "SteamOS の置き場所を候補に持つ" do
    Runtime::CaBundle::CANDIDATES.should contain("/etc/ssl/certs/ca-certificates.crt")
    Runtime::CaBundle::CANDIDATES.should contain("/etc/ssl/cert.pem")
  end

  it "実行ファイルに埋まっている既定の場所を読める" do
    String.new(LibCrypto.x509_get_default_cert_file).should_not be_empty
    String.new(LibCrypto.x509_get_default_cert_dir).should_not be_empty
  end
end
