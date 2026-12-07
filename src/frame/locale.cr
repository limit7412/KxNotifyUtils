module Frame
  # Frame 版の表示の言語を決める。
  #
  # SteamOS は、Steam の表示言語を日本語にしてもシステムのロケールを変えない。
  # 環境変数の LANG は en_US.UTF-8 のままであり、日本語を選んだことは Steam の registry.vdf にしか残らない。
  # そのため auto では、環境変数より先に Steam の表示言語を見る。
  module Locale
    # Steam が表示言語を書くファイル。~/.steam は Steam のインストール先とは別に、Steam が常に作るディレクトリである。
    def self.steam_registry_path(env = ENV) : String?
      home = env["HOME"]?.presence
      return nil unless home
      File.join(home, ".steam", "registry.vdf")
    end

    # 設定の language から、使うロケール（ja か en）を決める。
    #
    # auto のときの順序は次のとおり。
    # 1. Steam の表示言語。japanese なら日本語、それ以外の値なら英語にする。
    # 2. Steam の表示言語が分からないときだけ、環境変数（LC_ALL、LC_MESSAGES、LANG）。日本語でなければ英語にする。
    def self.resolve(language : String, env = ENV, steam_language : String? = nil) : String
      return language if language.in?("ja", "en")

      if steam = steam_language.presence
        return steam.downcase == "japanese" ? "ja" : "en"
      end

      value = env["LC_ALL"]?.presence || env["LC_MESSAGES"]?.presence || env["LANG"]?.presence || ""
      value.downcase.starts_with?("ja") ? "ja" : "en"
    end

    # registry.vdf から Steam の表示言語を読む。ファイルが無い、読めない、値が無いときは nil を返す。
    def self.read_steam_language(path : String?) : String?
      return nil unless path
      steam_language(File.read(path))
    rescue File::Error | IO::Error
      nil
    end

    # registry.vdf の Software/Valve/Steam/language の値を取り出す。
    #
    # registry.vdf は KeyValues（VDF）の文字列で、次のように入れ子になっている。
    #
    # ```text
    # "Registry"
    # {
    #   "HKCU"
    #   {
    #     "Software"
    #     {
    #       "Valve"
    #       {
    #         "Steam"
    #         {
    #           "language"    "japanese"
    # ```
    #
    # キーの大文字と小文字は Steam の版によって揺れうるため、区別しない。
    # 構文が崩れていて読み切れないときは、そこまでに見つけた値を使う。書きかけの文字列は値にしない。
    def self.steam_language(content : String) : String?
      stack = [] of String
      pending : String? = nil
      user : String? = nil
      other : String? = nil

      each_token(content) do |token, quoted|
        if !quoted && token == "{"
          stack << (pending || "").downcase
          pending = nil
        elsif !quoted && token == "}"
          stack.pop?
          pending = nil
        elsif key = pending
          if key.downcase == "language" && steam_section?(stack)
            # 利用者ごとの値（HKCU）を、ほかの場所の値より優先する。
            if stack.includes?("hkcu")
              user = token
            else
              other = token
            end
          end
          pending = nil
        else
          pending = token
        end
      end

      user.presence || other.presence
    end

    private def self.steam_section?(stack : Array(String)) : Bool
      stack.size >= 3 && stack[-3..] == %w[software valve steam]
    end

    # VDF を字句に分ける。引用符で囲んだ文字列、`{`、`}`、引用符の無い語を順に渡す。
    # `//` から行末までは注釈として読み飛ばす。
    private def self.each_token(content : String, & : String, Bool ->) : Nil
      reader = Char::Reader.new(content)
      while reader.has_next?
        char = reader.current_char
        if char.whitespace?
          reader.next_char
        elsif char == '/' && reader.peek_next_char == '/'
          while reader.has_next? && reader.current_char != '\n'
            reader.next_char
          end
        elsif char == '{' || char == '}'
          yield char.to_s, false
          reader.next_char
        elsif char == '"'
          reader.next_char
          buffer = String::Builder.new
          while reader.has_next? && reader.current_char != '"'
            if reader.current_char == '\\' && reader.has_next?
              reader.next_char
              buffer << unescape(reader.current_char)
            else
              buffer << reader.current_char
            end
            reader.next_char
          end
          # 閉じる引用符が無いまま終わった文字列は、書きかけとみなして捨てる。
          break unless reader.has_next?
          reader.next_char
          yield buffer.to_s, true
        else
          buffer = String::Builder.new
          while reader.has_next? && !reader.current_char.whitespace? && !reader.current_char.in?('{', '}', '"')
            buffer << reader.current_char
            reader.next_char
          end
          yield buffer.to_s, false
        end
      end
    end

    private def self.unescape(char : Char) : Char
      case char
      when 'n' then '\n'
      when 't' then '\t'
      else          char
      end
    end
  end
end
