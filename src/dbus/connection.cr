require "socket"
require "./wire"

module DBus
  BUS_NAME      = "org.freedesktop.DBus"
  BUS_PATH      = "/org/freedesktop/DBus"
  BUS_INTERFACE = "org.freedesktop.DBus"

  # バスへの接続の抽象。通知の読み取り（desktop_notification）はこの形だけを見る。
  abstract class Connection
    # バスが割り当てた、この接続の名前（":1.42" の形）。
    abstract def unique_name : String

    # メソッドを呼び、返事を待って返す。エラーの返事では DBus::Error を投げる。
    # 待っている間に届いたほかのメッセージは溜めておき、あとで next_message が返す。
    abstract def call(
      destination : String, path : String, interface : String, member : String,
      signature : String = "", body : Bytes = Bytes.empty,
    ) : Message

    # 呼び出しへ返事を送る。
    abstract def reply(to : Message, signature : String = "", body : Bytes = Bytes.empty) : Nil

    # 呼び出しへエラーを返す。
    abstract def reply_error(to : Message, name : String, text : String) : Nil

    # 次のメッセージを待って返す。接続が閉じたら IO::Error を投げる。
    abstract def next_message : Message

    abstract def close : Nil
  end

  # UNIX ソケットでセッションバスへつなぐ実装。
  class SocketConnection < Connection
    getter unique_name : String = ""

    # 認証の返事 1 行の上限。
    AUTH_LINE_LIMIT = 512

    # セッションバスの場所を環境変数から決める。分からなければ nil を返す。
    #
    # systemd のユーザーユニットには DBUS_SESSION_BUS_ADDRESS が渡る。
    # 渡っていなければ、systemd がユーザーごとに置くソケット（$XDG_RUNTIME_DIR/bus）を使う。
    # 扱うのは unix:path= の形だけである。SteamOS のセッションバスはこの形で、抽象ソケットや TCP は使っていない。
    def self.session_bus_path(env = ENV) : String?
      address = env["DBUS_SESSION_BUS_ADDRESS"]?.presence
      return path_from_address(address) if address

      # 区切りは "/" と決めて書く。バスがあるのは Linux で、File.join は動かしている OS の区切りを使う。
      env["XDG_RUNTIME_DIR"]?.presence.try { |directory| "#{directory.rstrip('/')}/bus" }
    end

    # バスのアドレス（"unix:path=/tmp/dbus-XXXX,guid=…" の形）から、ソケットのパスを取り出す。
    # ";" で区切って並んだ候補のうち、unix:path= の形をした最初のものを使う。無ければ nil を返す。
    def self.path_from_address(address : String) : String?
      address.split(';').each do |candidate|
        next unless candidate.starts_with?("unix:")
        candidate.lchop("unix:").split(',').each do |pair|
          key, _, value = pair.partition('=')
          return unescape(value) if key == "path"
        end
      end
      nil
    end

    # アドレスの値は、英数字と一部の記号以外を %XX で書く。
    private def self.unescape(value : String) : String
      value.gsub(/%([0-9A-Fa-f]{2})/) { $1.to_u8(16).chr.to_s }
    end

    # 認証で名乗る uid。
    #
    # Windows には uid が無い。この接続は Frame 版（Linux）でしか使わないが、
    # spec は Windows の CI でもコンパイルするので、そこでも型が通るようにしてある。
    def self.current_uid : UInt32
      {% if flag?(:windows) %}
        0_u32
      {% else %}
        LibC.getuid
      {% end %}
    end

    # つないで認証し、Hello を済ませた接続を返す。
    def self.open(path : String, uid : UInt32 = current_uid) : SocketConnection
      socket = UNIXSocket.new(path)
      begin
        connection = new(socket)
        connection.authenticate(uid)
        connection.hello
        connection
      rescue exception
        socket.close rescue nil
        raise exception
      end
    end

    def initialize(@io : IO)
      @serial = 0_u32
      @pending = Deque(Message).new
    end

    # EXTERNAL で認証する。相手はソケットの持ち主の uid を見て確かめる。
    def authenticate(uid : UInt32) : Nil
      @io.write_byte(0_u8)
      @io << "AUTH EXTERNAL " << uid.to_s.to_slice.hexstring << "\r\n"
      @io.flush
      line = @io.gets(AUTH_LINE_LIMIT, chomp: true) || raise Error.new("認証の途中で接続が閉じた")
      raise Error.new("認証を断られた: #{line}") unless line.starts_with?("OK")
      @io << "BEGIN\r\n"
      @io.flush
    end

    def hello : Nil
      @unique_name = call(BUS_NAME, BUS_PATH, BUS_INTERFACE, "Hello").body.first?.try(&.as_s?) || ""
    end

    def call(
      destination : String, path : String, interface : String, member : String,
      signature : String = "", body : Bytes = Bytes.empty,
    ) : Message
      serial = next_serial
      write(Message.encode(
        Message::Type::MethodCall, serial, path: path, interface: interface, member: member,
        destination: destination, signature: signature, body: body))
      loop do
        message = Message.read(@io)
        if message.reply_serial == serial && (message.type.method_return? || message.type.error?)
          if message.type.error?
            raise Error.new("#{member} が失敗した: #{message.error_name} #{message.body.first?.try(&.as_s?)}")
          end
          return message
        end
        @pending << message
      end
    end

    def reply(to : Message, signature : String = "", body : Bytes = Bytes.empty) : Nil
      return if to.no_reply?

      write(Message.encode(
        Message::Type::MethodReturn, next_serial, reply_serial: to.serial, destination: to.sender,
        signature: signature, body: body))
    end

    def reply_error(to : Message, name : String, text : String) : Nil
      return if to.no_reply?

      writer = Writer.new
      writer.string(text)
      write(Message.encode(
        Message::Type::Error, next_serial, error_name: name, reply_serial: to.serial, destination: to.sender,
        signature: "s", body: writer.to_slice))
    end

    def next_message : Message
      @pending.shift? || Message.read(@io)
    end

    def close : Nil
      @io.close
    rescue IO::Error
    end

    private def next_serial : UInt32
      @serial = @serial == UInt32::MAX ? 1_u32 : @serial + 1
    end

    private def write(bytes : Bytes) : Nil
      @io.write(bytes)
      @io.flush
    end
  end
end
