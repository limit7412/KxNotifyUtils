module Frame
  # コマンドの解釈。
  #
  # 引数を読んで何を実行するかを決めるだけで、実行は composition root（frame_main.cr）が行う。
  module CLI
    enum Command
      Run
      Install
      Uninstall
      Status
      Token
      Update
      Start
      Stop
      Autostart
      Version
      Help
    end

    # 解釈の結果。
    #
    # token は install と token に渡された共有トークン、flag は update の --auto と token の --reset である。
    # target は autostart の切り替え先（on、off）で、無ければ状態を見せるだけである。
    # error が入っていれば、使い方の誤りとして終了コード 2 で終える。空文字は、引数が無かったことを表す。
    record Parsed, command : Command, token : String? = nil, flag : Bool = false, error : String? = nil,
      target : String? = nil

    # autostart が受け付ける綴り。
    AUTOSTART = ["on", "off"]

    def self.parse(args : Array(String)) : Parsed
      name = args.first?
      rest = args[1..]? || [] of String
      case name
      when "run"       then no_argument(Command::Run, rest)
      when "uninstall" then no_argument(Command::Uninstall, rest)
      when "status"    then no_argument(Command::Status, rest)
      when "start"     then no_argument(Command::Start, rest)
      when "stop"      then no_argument(Command::Stop, rest)
      when "autostart"
        return Parsed.new(Command::Autostart) if rest.empty?
        return Parsed.new(Command::Autostart, target: rest[0]) if rest.size == 1 && AUTOSTART.includes?(rest[0])
        Parsed.new(Command::Autostart, error: "frame.cli.autostart_usage")
      when "install"
        # --token は PC 版からのインストールが付ける。PC 版が決めたトークンを Frame 版に持たせる。
        return Parsed.new(Command::Install) if rest.empty?
        return Parsed.new(Command::Install, token: rest[1]) if rest.size == 2 && rest[0] == "--token"
        Parsed.new(Command::Install, error: "frame.cli.install_usage")
      when "token"
        return Parsed.new(Command::Token) if rest.empty?
        return Parsed.new(Command::Token, flag: true) if rest == ["--reset"]
        Parsed.new(Command::Token, error: "frame.cli.token_usage")
      when "update"
        # --auto は自動更新のタイマーが付ける。設定の auto_update に従う。
        return Parsed.new(Command::Update) if rest.empty?
        return Parsed.new(Command::Update, flag: true) if rest == ["--auto"]
        Parsed.new(Command::Update, error: "frame.cli.update_usage")
      when "version", "--version" then Parsed.new(Command::Version)
      when "help", "--help", "-h" then Parsed.new(Command::Help)
      when nil                    then Parsed.new(Command::Help, error: "")
      else
        Parsed.new(Command::Help, error: "frame.cli.unknown_command")
      end
    end

    private def self.no_argument(command : Command, rest : Array(String)) : Parsed
      return Parsed.new(command) if rest.empty?
      Parsed.new(command, error: "frame.cli.unexpected_argument")
    end
  end
end
