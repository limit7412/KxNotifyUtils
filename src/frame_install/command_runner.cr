require "log"

module FrameInstall
  # 外部のコマンドを走らせ、出力を 1 行ずつ渡して終了コードを返す。
  #
  # ssh と ssh-keygen を呼ぶために使う。実装を分けてあるのは、Windows では
  # 標準ライブラリの Process をそのまま使えないためである（HiddenProcessRunner）。
  abstract class CommandRunner
    # 起動できなかったときの終了コード。シェルが「コマンドが無い」に使う値に合わせた。
    NOT_STARTED = 127

    abstract def run(program : String, arguments : Array(String), & : String ->) : Int32

    def self.default : CommandRunner
      {% if flag?(:windows) %}
        HiddenProcessRunner.new
      {% else %}
        PipeProcessRunner.new
      {% end %}
    end
  end

  # 少しずつ届くバイト列を行に切る。
  #
  # 文字列にしてから切らないのは、読み出しの切れ目が UTF-8 の 1 文字の途中に来ることがあるためである。
  class LineSplitter
    def initialize
      @pending = IO::Memory.new
    end

    def feed(bytes : Bytes, & : String ->) : Nil
      start = 0
      bytes.each_with_index do |byte, index|
        next unless byte == '\n'.ord

        @pending.write(bytes[start, index - start])
        yield take
        start = index + 1
      end
      @pending.write(bytes[start, bytes.size - start])
    end

    # 改行で終わっていない残りを渡す。
    def finish(& : String ->) : Nil
      yield take unless @pending.empty?
    end

    private def take : String
      line = String.new(@pending.to_slice).rstrip('\r').scrub
      @pending.clear
      line
    end
  end

  # 標準ライブラリの Process で走らせる実装。Windows 以外と spec で使う。
  class PipeProcessRunner < CommandRunner
    Log = ::Log.for("frame_install")

    def run(program : String, arguments : Array(String), & : String ->) : Int32
      Process.run(program, arguments, input: Process::Redirect::Close, output: :pipe, error: :pipe) do |process|
        # 標準エラーを読まずに置くと、パイプが埋まった時点で相手が止まる。
        errors = Channel(Nil).new
        spawn do
          process.error.each_line { |line| Log.debug { "#{program}: #{line}" } }
        ensure
          errors.send(nil)
        end
        process.output.each_line { |line| yield line }
        errors.receive
      end
      $?.exit_code? || NOT_STARTED
    rescue exception : File::NotFoundError | IO::Error
      Log.warn { "#{program} を起動できなかった: #{exception.message}" }
      NOT_STARTED
    end
  end

  {% if flag?(:windows) %}
    # コンソールのウィンドウを出さずに走らせる実装。
    #
    # 配布物は /SUBSYSTEM:WINDOWS でリンクしており、コンソールを持たない。
    # その状態から ssh.exe のようなコンソールのプログラムを起動すると、Windows は新しい
    # コンソールのウィンドウを作って見せる。標準ライブラリの Process は起動のフラグを
    # 指定できないため、CreateProcessW を CREATE_NO_WINDOW 付きで直に呼ぶ。
    #
    # 出力はパイプではなく一時ファイルで受け、終了を待つあいだ追記分を読む。
    # パイプの読み出しは相手が書くまで戻らず、その間は主ループごと止まる。
    # ファイルなら読める分だけを読んで戻れるため、スレッドを足さずに済む。
    class HiddenProcessRunner < CommandRunner
      Log = ::Log.for("frame_install")

      CREATE_NO_WINDOW = 0x08000000_u32
      POLL_INTERVAL    = 100.milliseconds

      def run(program : String, arguments : Array(String), & : String ->) : Int32
        path = File.tempname("kxnotifyutils-frame-install", ".log")
        output = inheritable_file(path)
        return NOT_STARTED if output == LibC::INVALID_HANDLE_VALUE

        process = start(program, arguments, output)
        LibC.CloseHandle(output)
        return NOT_STARTED unless process

        begin
          File.open(path) do |file|
            lines = LineSplitter.new
            chunk = Bytes.new(4096)
            loop do
              finished = LibC.WaitForSingleObject(process, 0) != LibC::WAIT_TIMEOUT
              while (count = file.read(chunk)) > 0
                lines.feed(chunk[0, count]) { |line| yield line }
              end
              if finished
                lines.finish { |line| yield line }
                break
              end
              sleep POLL_INTERVAL
            end
          end

          code = 0_u32
          LibC.GetExitCodeProcess(process, pointerof(code))
          code.to_i32!
        ensure
          LibC.CloseHandle(process)
        end
      ensure
        File.delete?(path) if path
      end

      # 子プロセスへ渡せる書き込み用のハンドルを開く。
      private def inheritable_file(path : String) : LibC::HANDLE
        security = LibC::SECURITY_ATTRIBUTES.new
        security.nLength = sizeof(LibC::SECURITY_ATTRIBUTES)
        security.bInheritHandle = 1
        LibC.CreateFileW(
          path.to_utf16, LibC::FILE_GENERIC_WRITE, LibC::DEFAULT_SHARE_MODE,
          pointerof(security), LibC::CREATE_ALWAYS, LibC::FILE_ATTRIBUTE_NORMAL, LibC::HANDLE.null)
      end

      # 起動してプロセスのハンドルを返す。起動できなければ nil を返す。
      private def start(program : String, arguments : Array(String), output : LibC::HANDLE) : LibC::HANDLE?
        startup = LibC::STARTUPINFOW.new
        startup.cb = sizeof(LibC::STARTUPINFOW)
        startup.dwFlags = LibC::STARTF_USESTDHANDLES
        # 標準入力は渡さない。ssh がパスワードや確認を求めても、答える相手がいない。
        startup.hStdInput = LibC::HANDLE.null
        startup.hStdOutput = output
        startup.hStdError = output

        information = LibC::PROCESS_INFORMATION.new
        # CreateProcessW はコマンドラインのバッファを書き換えることがあるため、複製を渡す。
        command_line = Process.quote_windows([program] + arguments).to_utf16.to_unsafe
        started = LibC.CreateProcessW(
          nil, command_line, nil, nil, 1, CREATE_NO_WINDOW, nil, nil,
          pointerof(startup), pointerof(information))
        if started == 0
          Log.warn { "#{program} を起動できなかった: #{WinError.value.message}" }
          return nil
        end

        LibC.CloseHandle(information.hThread)
        information.hProcess
      end
    end
  {% end %}
end
