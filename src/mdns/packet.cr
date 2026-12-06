# mDNS のパケットの組み立てと解析。
#
# ソケットを持たない純粋関数だけを置く。
# 送受信は使う側が行い、ここは固定のバイト列で確かめられるようにしておく。
#
# 名前の比較は大文字と小文字を区別しない。DNS の名前はそう比べる決まりである。
module Mdns
  TYPE_A   =   1_u16
  TYPE_PTR =  12_u16
  TYPE_TXT =  16_u16
  TYPE_SRV =  33_u16
  TYPE_ANY = 255_u16
  CLASS_IN =   1_u16
  # 問い合わせの class の最上位ビット。応答を送信元へユニキャストで返すよう求める（RFC 6762 5.4 節）。
  UNICAST_RESPONSE = 0x8000_u16
  # 応答の class の最上位ビット。このレコードの持ち主が自分だけであることを表す（RFC 6762 10.2 節）。
  CACHE_FLUSH = 0x8000_u16
  # 応答のフラグ。応答であり、権威を持つ。
  FLAGS_RESPONSE = 0x8400_u16

  HEADER_SIZE = 12
  # 圧縮ポインタを辿る回数の上限。壊れた応答がポインタで輪を作っても止まるようにする。
  MAX_POINTER_JUMPS = 64
  # ラベル 1 つの上限（RFC 1035 2.3.4 節）。
  MAX_LABEL_SIZE = 63

  # 解析の途中でパケットの形が崩れていたときに投げる。外へは出さず nil や空へ畳む。
  class MalformedError < Exception
  end

  # 問い合わせ 1 問。
  record Question, name : String, type : UInt16, unicast : Bool

  # service の PTR を問う 1 問だけのパケット。
  #
  # 一時ポートから送るため、応答はユニキャストで返ってくる。
  # 5353 へ bind せずに済むので、同じ PC の他の mDNS 実装とポートを取り合わない。
  def self.query(service : String) : Bytes
    io = IO::Memory.new
    # id、flags、問い合わせ数、回答数、権威数、追加数。
    {0_u16, 0_u16, 1_u16, 0_u16, 0_u16, 0_u16}.each { |value| write_u16(io, value) }
    write_name(io, service)
    write_u16(io, TYPE_PTR)
    write_u16(io, CLASS_IN | UNICAST_RESPONSE)
    io.to_slice
  end

  # パケットが問い合わせなら、その問いを返す。応答や崩れたパケットでは空を返す。
  def self.questions(packet : Bytes) : Array(Question)
    result = [] of Question
    return result if packet.size < HEADER_SIZE
    return result unless packet[2] & 0x80 == 0

    offset = HEADER_SIZE
    read_u16(packet, 4).times do
      name, offset = read_name(packet, offset)
      type = read_u16(packet, offset)
      klass = read_u16(packet, offset + 2)
      offset += 4
      result << Question.new(name, type, klass & UNICAST_RESPONSE != 0)
    end
    result
  rescue MalformedError | IndexError
    [] of Question
  end

  # サービスを名乗る応答。PTR、SRV、TXT の 3 レコードを回答に置く。
  #
  # A レコードは置かない。受け取った側は、応答の送信元のアドレスを接続先に使う。
  # 自分のアドレスを調べて載せると、インターフェースが複数あるときに届かないほうを載せうる。
  def self.announcement(service : String, instance : String, host : String, port : Int32, text : Array(String), ttl : UInt32 = 120_u32) : Bytes
    io = IO::Memory.new
    {0_u16, FLAGS_RESPONSE, 0_u16, 3_u16, 0_u16, 0_u16}.each { |value| write_u16(io, value) }

    # PTR は同じ種別を複数の機器が持つため、cache flush を立てない。
    write_record(io, service, TYPE_PTR, CLASS_IN, ttl) { |data| write_name(data, instance) }
    write_record(io, instance, TYPE_SRV, CLASS_IN | CACHE_FLUSH, ttl) do |data|
      # priority、weight、port、target。
      write_u16(data, 0_u16)
      write_u16(data, 0_u16)
      write_u16(data, port.to_u16)
      write_name(data, host)
    end
    write_record(io, instance, TYPE_TXT, CLASS_IN | CACHE_FLUSH, ttl) do |data|
      entries = text.empty? ? [""] : text
      entries.each do |entry|
        bytes = entry.to_slice
        raise ArgumentError.new("TXT の 1 項目は 255 バイトまでである") if bytes.size > 255
        data.write_byte(bytes.size.to_u8)
        data.write(bytes)
      end
    end
    io.to_slice
  end

  # 応答から instance の SRV レコードを探し、そのポートを返す。無ければ nil を返す。
  #
  # SRV は回答にも追加にも置かれうるので、問い合わせ以外の全レコードを見る。
  # 応答の形が崩れていても例外は出さず、見つからなかったものとして扱う。
  def self.find_port(packet : Bytes, instance : String) : Int32?
    return nil if packet.size < HEADER_SIZE
    # 最上位ビットが 0 のものは問い合わせであり、他の機器の問い合わせが届くこともある。
    return nil unless packet[2] & 0x80 != 0

    questions = read_u16(packet, 4)
    records = read_u16(packet, 6).to_i + read_u16(packet, 8) + read_u16(packet, 10)
    offset = HEADER_SIZE
    questions.times do
      _, offset = read_name(packet, offset)
      offset += 4
    end

    records.times do
      name, offset = read_name(packet, offset)
      type = read_u16(packet, offset)
      length = read_u16(packet, offset + 8).to_i
      data = offset + 10
      raise MalformedError.new if data + length > packet.size

      if type == TYPE_SRV && length >= 6 && name.compare(instance, case_insensitive: true) == 0
        port = read_u16(packet, data + 4).to_i
        return port unless port == 0
      end
      offset = data + length
    end
    nil
  rescue MalformedError | IndexError
    nil
  end

  private def self.write_u16(io : IO, value : UInt16) : Nil
    io.write_bytes(value, IO::ByteFormat::BigEndian)
  end

  private def self.write_name(io : IO, name : String) : Nil
    name.split('.').each do |label|
      next if label.empty?
      raise ArgumentError.new("ラベルが長すぎる: #{label}") if label.bytesize > MAX_LABEL_SIZE
      io.write_byte(label.bytesize.to_u8)
      io << label
    end
    io.write_byte(0_u8)
  end

  # レコード 1 つを書く。データの長さは、ブロックが書いた分から決める。
  private def self.write_record(io : IO, name : String, type : UInt16, klass : UInt16, ttl : UInt32, & : IO::Memory ->) : Nil
    write_name(io, name)
    write_u16(io, type)
    write_u16(io, klass)
    io.write_bytes(ttl, IO::ByteFormat::BigEndian)
    data = IO::Memory.new
    yield data
    write_u16(io, data.size.to_u16)
    io.write(data.to_slice)
  end

  # offset から名前を読み、ラベルを "." で繋いだものと、名前の直後の位置を返す。
  #
  # 圧縮ポインタを辿った場合、直後の位置はポインタの次になる。
  private def self.read_name(packet : Bytes, offset : Int32) : {String, Int32}
    labels = [] of String
    position = offset
    after = nil.as(Int32?)
    jumps = 0
    loop do
      length = packet[position]
      if length == 0
        return {labels.join('.'), after || position + 1}
      elsif length & 0xC0 == 0xC0
        jumps += 1
        raise MalformedError.new if jumps > MAX_POINTER_JUMPS
        after ||= position + 2
        position = ((length.to_i & 0x3F) << 8) | packet[position + 1]
      elsif length & 0xC0 == 0
        start = position + 1
        raise MalformedError.new if start + length > packet.size
        labels << String.new(packet[start, length])
        position = start + length
      else
        # 0x40 と 0x80 は拡張ラベルの予約であり、mDNS のパケットには現れない。
        raise MalformedError.new
      end
    end
  end

  private def self.read_u16(packet : Bytes, offset : Int32) : UInt16
    raise MalformedError.new if offset + 2 > packet.size
    (packet[offset].to_u16 << 8) | packet[offset + 1]
  end
end
