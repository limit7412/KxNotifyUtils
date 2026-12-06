require "compress/zlib"
require "digest/crc32"

module DesktopNotification
  # 通知に載ってきた生の画素を PNG へ直す。
  #
  # 通知の仕様は、画像を画素の並び（ヒントの image-data）で渡すことを許している。
  # ブラウザや Electron のアプリは、アイコンをこの形で渡す。
  # XSOverlay が受け取るのは PNG の base64 なので、送る前にここで PNG にする。
  module Png
    SIGNATURE = Bytes[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]

    # 受け付ける 1 辺の上限。通知のアイコンとして使うので、これより大きい画像は載せない。
    MAX_SIDE = 512

    # 画素の並びを PNG にする。扱えない形なら nil を返す。
    #
    # data は 1 画素が channels バイト（RGB か RGBA、各 8 ビット）で、1 行が rowstride バイトである。
    def self.encode(width : Int32, height : Int32, rowstride : Int32, bits : Int32, channels : Int32, data : Bytes) : Bytes?
      return nil unless bits == 8 && channels.in?(3, 4)
      return nil unless width.in?(1..MAX_SIDE) && height.in?(1..MAX_SIDE)
      row_size = width * channels
      return nil if rowstride < row_size
      return nil if data.size < (height - 1).to_i64 * rowstride + row_size

      # 各行の先頭にフィルターの種類を置く。0 は「加工しない」である。
      pixels = IO::Memory.new((row_size + 1) * height)
      height.times do |row|
        pixels.write_byte(0_u8)
        pixels.write(data[row * rowstride, row_size])
      end
      compressed = IO::Memory.new
      Compress::Zlib::Writer.open(compressed) { |zlib| zlib.write(pixels.to_slice) }

      header = IO::Memory.new(13)
      header.write_bytes(width.to_u32, IO::ByteFormat::BigEndian)
      header.write_bytes(height.to_u32, IO::ByteFormat::BigEndian)
      header.write_byte(8_u8)
      # 色の種類。2 は RGB、6 は RGBA。
      header.write_byte(channels == 4 ? 6_u8 : 2_u8)
      header.write_byte(0_u8)
      header.write_byte(0_u8)
      header.write_byte(0_u8)

      png = IO::Memory.new
      png.write(SIGNATURE)
      chunk(png, "IHDR", header.to_slice)
      chunk(png, "IDAT", compressed.to_slice)
      chunk(png, "IEND", Bytes.empty)
      png.to_slice
    end

    private def self.chunk(io : IO, type : String, data : Bytes) : Nil
      io.write_bytes(data.size.to_u32, IO::ByteFormat::BigEndian)
      io.write(type.to_slice)
      io.write(data)
      crc = Digest::CRC32.update(data, Digest::CRC32.checksum(type.to_slice))
      io.write_bytes(crc, IO::ByteFormat::BigEndian)
    end
  end
end
