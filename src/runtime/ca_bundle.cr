require "openssl"

lib LibCrypto
  fun x509_get_default_cert_file = X509_get_default_cert_file : UInt8*
  fun x509_get_default_cert_dir = X509_get_default_cert_dir : UInt8*
end

module Runtime
  # TLS の検証に使う認証局の証明書の場所を、OpenSSL へ教える。
  #
  # Frame 版は OpenSSL を静的に取り込んでいる。
  # OpenSSL が証明書を探す既定の場所はビルドした環境のもの（Ubuntu の /usr/lib/ssl）で、実行ファイルに埋まっている。
  # SteamOS にはその場所が無いので、何もしないと認証局を 1 つも読めず、HTTPS の接続がすべて失敗する。
  # 既定の場所が無いときに限り、ディストリビューションごとの置き場所から探して SSL_CERT_FILE へ入れる。
  module CaBundle
    FILE_VARIABLE      = "SSL_CERT_FILE"
    DIRECTORY_VARIABLE = "SSL_CERT_DIR"

    # 認証局の証明書をまとめたファイルの、ディストリビューションごとの置き場所。上から順に探す。
    CANDIDATES = [
      # Debian、Ubuntu、Arch、SteamOS
      "/etc/ssl/certs/ca-certificates.crt",
      # Arch、SteamOS、Alpine
      "/etc/ssl/cert.pem",
      # Arch、SteamOS（上の 2 つのリンク先）
      "/etc/ca-certificates/extracted/tls-ca-bundle.pem",
      # Fedora、RHEL
      "/etc/pki/tls/certs/ca-bundle.crt",
      # openSUSE
      "/etc/ssl/ca-bundle.pem",
    ]

    # 実行ファイルに埋まっている既定の場所を使えないときに、見つけたファイルを SSL_CERT_FILE へ入れる。
    # 入れたファイルの場所を返す。何もしなかったときは nil を返す。
    #
    # TLS の接続を作る前に呼ぶ。OpenSSL が環境変数を読むのは、接続の設定を作るときである。
    def self.configure(
      env = ENV,
      default_file : String = String.new(LibCrypto.x509_get_default_cert_file),
      default_directory : String = String.new(LibCrypto.x509_get_default_cert_dir),
      candidates : Array(String) = CANDIDATES,
    ) : String?
      # 利用者が場所を決めているなら、それに従う。
      return nil if env[FILE_VARIABLE]?.presence || env[DIRECTORY_VARIABLE]?.presence
      return nil if usable_file?(default_file) || usable_directory?(default_directory)

      found = candidates.find { |path| usable_file?(path) }
      env[FILE_VARIABLE] = found if found
      @@chosen = found
    end

    # configure が SSL_CERT_FILE へ入れたファイル。入れていなければ nil。ログへ出すために持つ。
    class_getter chosen : String?

    private def self.usable_file?(path : String) : Bool
      File.file?(path) && File::Info.readable?(path) && File.size(path) > 0
    rescue File::Error
      false
    end

    private def self.usable_directory?(path : String) : Bool
      Dir.exists?(path) && !Dir.empty?(path)
    rescue File::Error
      false
    end
  end
end
