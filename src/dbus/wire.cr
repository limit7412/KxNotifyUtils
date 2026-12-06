require "io/memory"

# D-Bus のメッセージの組み立てと解析。
#
# Frame 版がデスクトップの通知（org.freedesktop.Notifications）を読むために使う。
# libdbus は使わない。Frame 版の実行ファイルは、動的な依存を glibc だけに絞ってある（scripts/build-frame.sh）。
# 使う範囲はメソッドの呼び出しと返事、シグナルの受け取りに限られ、ワイヤ形式を直に扱っても量は小さい。
#
# 形式は D-Bus Specification の「Message Protocol」にある。
module DBus
  class Error < Exception
  end

  # 受け取る 1 通の上限。仕様の上限は 128 MiB だが、通知に載る画像を含めてもここまでは要らない。
  MAX_MESSAGE_SIZE = 32 * 1024 * 1024

  # 入れ子の深さの上限。壊れた、または作為的なシグネチャで再帰し続けないようにする。
  MAX_DEPTH = 32

  # 解析した値。JSON::Any と同じく、入れ子の値を 1 つの型で包む。
  #
  # バイトの配列（ay）は Bytes、それ以外の配列と構造体は Array(Value)、辞書は Hash(String, Value) にする。
  # 辞書のキーは文字列へ直す。通知で読む辞書（ヒント）はキーが文字列である。
  struct Value
    alias Raw = Bool | UInt8 | Int16 | UInt16 | Int32 | UInt32 | Int64 | UInt64 | Float64 | String | Bytes | Array(Value) | Hash(String, Value)

    getter raw : Raw

    def initialize(@raw : Raw)
    end

    def as_s? : String?
      @raw.as?(String)
    end

    def as_bool? : Bool?
      @raw.as?(Bool)
    end

    def as_bytes? : Bytes?
      @raw.as?(Bytes)
    end

    def as_a? : Array(Value)?
      @raw.as?(Array(Value))
    end

    def as_h? : Hash(String, Value)?
      @raw.as?(Hash(String, Value))
    end

    # 整数として読む。幅と符号の違いは問わない。
    def as_i? : Int64?
      case value = @raw
      when UInt8, Int16, UInt16, Int32, UInt32, Int64 then value.to_i64
      when UInt64                                     then value > Int64::MAX ? nil : value.to_i64
      end
    end

    def to_s(io : IO) : Nil
      io << @raw
    end
  end

  # 型ごとの境界。値はこの倍数の位置から始まる。
  def self.alignment(type : Char) : Int32
    case type
    when 'y', 'g', 'v'                then 1
    when 'n', 'q'                     then 2
    when 'b', 'i', 'u', 'h', 's', 'o' then 4
    when 'a'                          then 4
    when 'x', 't', 'd', '(', '{'      then 8
    else                                   raise Error.new("知らない型: #{type}")
    end
  end

  # シグネチャの index から始まる型 1 つの、次の位置を返す。
  def self.skip_type(signature : String, index : Int32, depth : Int32 = 0) : Int32
    raise Error.new("シグネチャの入れ子が深すぎる") if depth > MAX_DEPTH
    type = signature[index]? || raise Error.new("シグネチャが途中で終わっている")
    case type
    when 'a'
      skip_type(signature, index + 1, depth + 1)
    when '(', '{'
      close = type == '(' ? ')' : '}'
      position = index + 1
      loop do
        current = signature[position]? || raise Error.new("シグネチャの括弧が閉じていない")
        return position + 1 if current == close
        position = skip_type(signature, position, depth + 1)
      end
    else
      alignment(type)
      index + 1
    end
  end

  # バイト列から値を読む。
  class Reader
    getter position : Int32

    def initialize(@data : Bytes, @format : IO::ByteFormat, @position : Int32 = 0)
    end

    # シグネチャに並ぶ型を順に読む。
    def read(signature : String) : Array(Value)
      values = [] of Value
      index = 0
      while index < signature.size
        value, index = read_one(signature, index, 0)
        values << value
      end
      values
    end

    def align(boundary : Int32) : Nil
      @position = (@position + boundary - 1) // boundary * boundary
    end

    private def take(size : Int32) : Bytes
      raise Error.new("メッセージが途中で終わっている") if size < 0 || @position + size > @data.size
      slice = @data[@position, size]
      @position += size
      slice
    end

    private def number(type : T.class) : T forall T
      align(sizeof(T))
      @format.decode(T, take(sizeof(T)))
    end

    private def string(length : Int32) : String
      text = String.new(take(length))
      take(1)
      text
    end

    # index の型を 1 つ読み、値と、シグネチャの次の位置を返す。
    private def read_one(signature : String, index : Int32, depth : Int32) : {Value, Int32}
      raise Error.new("値の入れ子が深すぎる") if depth > MAX_DEPTH
      type = signature[index]? || raise Error.new("シグネチャが途中で終わっている")
      following = index + 1
      value = case type
              when 'y' then Value.new(take(1)[0])
              when 'b' then Value.new(number(UInt32) != 0)
              when 'n' then Value.new(number(Int16))
              when 'q' then Value.new(number(UInt16))
              when 'i' then Value.new(number(Int32))
              when 'u' then Value.new(number(UInt32))
              when 'h' then Value.new(number(UInt32))
              when 'x' then Value.new(number(Int64))
              when 't' then Value.new(number(UInt64))
              when 'd' then Value.new(number(Float64))
              when 's', 'o'
                Value.new(string(number(UInt32).to_i32!))
              when 'g'
                Value.new(string(take(1)[0].to_i32))
              when 'v'
                inner = string(take(1)[0].to_i32)
                raise Error.new("variant の中身が 1 つの型ではない") if inner.empty? || DBus.skip_type(inner, 0) != inner.size
                read_one(inner, 0, depth + 1)[0]
              when 'a'
                following = DBus.skip_type(signature, index + 1)
                read_array(signature, index + 1, depth)
              when '('
                align(8)
                members = [] of Value
                position = index + 1
                until signature[position]? == ')'
                  member, position = read_one(signature, position, depth + 1)
                  members << member
                end
                following = position + 1
                Value.new(members)
              else
                raise Error.new("読めない型: #{type}")
              end
      {value, following}
    end

    private def read_array(signature : String, element : Int32, depth : Int32) : Value
      length = number(UInt32)
      raise Error.new("配列が長すぎる") if length > MAX_MESSAGE_SIZE
      type = signature[element]? || raise Error.new("配列の要素の型が無い")
      # 要素が 1 つも無くても、要素の境界までは詰め物が入る。
      align(DBus.alignment(type))
      finish = @position + length.to_i32
      raise Error.new("配列がメッセージの外まで続いている") if finish > @data.size

      case type
      when 'y'
        Value.new(take(length.to_i32))
      when '{'
        entries = {} of String => Value
        while @position < finish
          align(8)
          key, position = read_one(signature, element + 1, depth + 1)
          value, _ = read_one(signature, position, depth + 1)
          entries[key.to_s] = value
        end
        Value.new(entries)
      else
        items = [] of Value
        while @position < finish
          item, _ = read_one(signature, element, depth + 1)
          items << item
        end
        Value.new(items)
      end
    end
  end

  # 値をバイト列へ書く。リトルエンディアンで書く。
  class Writer
    def initialize
      @io = IO::Memory.new
    end

    def to_slice : Bytes
      @io.to_slice
    end

    def align(boundary : Int32) : Nil
      padding = (boundary - @io.pos % boundary) % boundary
      padding.times { @io.write_byte(0_u8) }
    end

    def byte(value : UInt8) : Nil
      @io.write_byte(value)
    end

    def uint32(value : UInt32) : Nil
      align(4)
      @io.write_bytes(value, IO::ByteFormat::LittleEndian)
    end

    def int32(value : Int32) : Nil
      align(4)
      @io.write_bytes(value, IO::ByteFormat::LittleEndian)
    end

    # 文字列（s）とオブジェクトのパス（o）は同じ形である。
    def string(value : String) : Nil
      uint32(value.bytesize.to_u32)
      @io.write(value.to_slice)
      @io.write_byte(0_u8)
    end

    def signature(value : String) : Nil
      @io.write_byte(value.bytesize.to_u8)
      @io.write(value.to_slice)
      @io.write_byte(0_u8)
    end

    # 配列を書く。ブロックの中で要素を書く。長さは、要素の境界へ揃えたあとの分だけを数える。
    def array(element_alignment : Int32, &) : Nil
      align(4)
      length_position = @io.pos
      @io.write_bytes(0_u32, IO::ByteFormat::LittleEndian)
      align(element_alignment)
      start = @io.pos
      yield
      finish = @io.pos
      @io.pos = length_position
      @io.write_bytes((finish - start).to_u32, IO::ByteFormat::LittleEndian)
      @io.pos = finish
    end

    def strings(values : Array(String)) : Nil
      array(4) { values.each { |value| string(value) } }
    end
  end

  # メッセージ 1 通。
  class Message
    enum Type : UInt8
      MethodCall   = 1
      MethodReturn = 2
      Error        = 3
      Signal       = 4
    end

    # 返事を待たない呼び出しに立つ印。
    NO_REPLY_EXPECTED = 0x1_u8

    FIELD_PATH         = 1_u8
    FIELD_INTERFACE    = 2_u8
    FIELD_MEMBER       = 3_u8
    FIELD_ERROR_NAME   = 4_u8
    FIELD_REPLY_SERIAL = 5_u8
    FIELD_DESTINATION  = 6_u8
    FIELD_SENDER       = 7_u8
    FIELD_SIGNATURE    = 8_u8

    getter type : Type
    getter flags : UInt8
    getter serial : UInt32
    getter path : String
    getter interface : String
    getter member : String
    getter error_name : String
    getter reply_serial : UInt32
    getter destination : String
    getter sender : String
    getter signature : String
    getter body : Array(Value)

    def initialize(
      @type : Type, @serial : UInt32, @flags : UInt8 = 0_u8, @path : String = "", @interface : String = "",
      @member : String = "", @error_name : String = "", @reply_serial : UInt32 = 0_u32, @destination : String = "",
      @sender : String = "", @signature : String = "", @body : Array(Value) = [] of Value,
    )
    end

    def no_reply? : Bool
      @flags & NO_REPLY_EXPECTED != 0
    end

    # 送るバイト列を組み立てる。body は、signature の順に Writer で書いたものを渡す。
    def self.encode(
      type : Type, serial : UInt32, path : String = "", interface : String = "", member : String = "",
      error_name : String = "", reply_serial : UInt32 = 0_u32, destination : String = "", signature : String = "",
      body : Bytes = Bytes.empty, flags : UInt8 = 0_u8,
    ) : Bytes
      writer = Writer.new
      writer.byte('l'.ord.to_u8)
      writer.byte(type.value)
      writer.byte(flags)
      writer.byte(1_u8)
      writer.uint32(body.size.to_u32)
      writer.uint32(serial)
      writer.array(8) do
        field(writer, FIELD_PATH, "o", path) unless path.empty?
        field(writer, FIELD_INTERFACE, "s", interface) unless interface.empty?
        field(writer, FIELD_MEMBER, "s", member) unless member.empty?
        field(writer, FIELD_ERROR_NAME, "s", error_name) unless error_name.empty?
        unless reply_serial == 0
          writer.align(8)
          writer.byte(FIELD_REPLY_SERIAL)
          writer.signature("u")
          writer.uint32(reply_serial)
        end
        field(writer, FIELD_DESTINATION, "s", destination) unless destination.empty?
        unless signature.empty?
          writer.align(8)
          writer.byte(FIELD_SIGNATURE)
          writer.signature("g")
          writer.signature(signature)
        end
      end
      writer.align(8)
      header = writer.to_slice
      result = Bytes.new(header.size + body.size)
      header.copy_to(result)
      body.copy_to(result + header.size)
      result
    end

    private def self.field(writer : Writer, code : UInt8, type : String, value : String) : Nil
      writer.align(8)
      writer.byte(code)
      writer.signature(type)
      writer.string(value)
    end

    # ストリームから 1 通を読む。接続が閉じていれば IO::EOFError を投げる。
    def self.read(io : IO) : Message
      fixed = Bytes.new(16)
      io.read_fully(fixed)
      format = case fixed[0].chr
               when 'l' then IO::ByteFormat::LittleEndian
               when 'B' then IO::ByteFormat::BigEndian
               else          raise Error.new("バイト順の印が読めない")
               end
      type = Type.from_value?(fixed[1]) || raise Error.new("知らない種類のメッセージ: #{fixed[1]}")
      body_size = format.decode(UInt32, fixed[4, 4])
      serial = format.decode(UInt32, fixed[8, 4])
      fields_size = format.decode(UInt32, fixed[12, 4])
      if body_size.to_u64 + fields_size.to_u64 > MAX_MESSAGE_SIZE
        raise Error.new("メッセージが大きすぎる")
      end

      padded = (16 + fields_size.to_i32 + 7) // 8 * 8
      header = Bytes.new(padded)
      fixed.copy_to(header)
      io.read_fully(header + 16)
      body = Bytes.new(body_size.to_i32)
      io.read_fully(body)

      path = interface = member = error_name = destination = sender = signature = ""
      reply_serial = 0_u32
      Reader.new(header, format, 12).read("a(yv)")[0].as_a?.try &.each do |entry|
        pair = entry.as_a?
        next unless pair && pair.size == 2
        value = pair[1]
        case pair[0].raw
        when FIELD_PATH         then path = value.as_s? || ""
        when FIELD_INTERFACE    then interface = value.as_s? || ""
        when FIELD_MEMBER       then member = value.as_s? || ""
        when FIELD_ERROR_NAME   then error_name = value.as_s? || ""
        when FIELD_REPLY_SERIAL then reply_serial = value.as_i?.try(&.to_u32!) || 0_u32
        when FIELD_DESTINATION  then destination = value.as_s? || ""
        when FIELD_SENDER       then sender = value.as_s? || ""
        when FIELD_SIGNATURE    then signature = value.as_s? || ""
        end
      end

      Message.new(
        type: type, serial: serial, flags: fixed[2], path: path, interface: interface, member: member,
        error_name: error_name, reply_serial: reply_serial, destination: destination, sender: sender,
        signature: signature, body: Reader.new(body, format).read(signature),
      )
    rescue exception : IndexError
      raise Error.new("メッセージの形が壊れている: #{exception.message}")
    end
  end
end
