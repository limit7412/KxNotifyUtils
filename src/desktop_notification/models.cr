require "base64"
require "json"
require "uri"
require "../dbus/wire"
require "../notify/models"
require "./png"

# ソース実装：デスクトップの通知。Frame 版が使う。
#
# Linux のデスクトップのアプリは、通知を D-Bus の org.freedesktop.Notifications へ送る。
# Windows 版が WinRT の UserNotificationListener で読むものに、Frame（SteamOS）ではこれが当たる。
# 形式は Desktop Notifications Specification にある。
module DesktopNotification
  SOURCE_ID = "desktop"

  BUS_NAME  = "org.freedesktop.Notifications"
  PATH      = "/org/freedesktop/Notifications"
  INTERFACE = "org.freedesktop.Notifications"

  # frame.json の desktop セクション。
  class Settings
    include JSON::Serializable

    property enabled : Bool = true
    # 通知を受け取るサービスがほかに無いとき、代わりを務めるか。
    #
    # SteamOS のゲームモードには、通知を受け取るサービス（デスクトップモードの Plasma にあたるもの）が無い。
    # 無いままだと、アプリは通知を送る前に諦めることがあり、読み取れる通知が流れない。
    property serve : Bool = true
    # 入れ子のデスクトップ（XSOverlay が VR の中へ出す Plasma）のバスも読むか。
    #
    # 入れ子のデスクトップは専用のセッションバスを持ち、その中のアプリの通知はそこへ流れる。
    property nested : Bool = true

    def initialize
    end
  end

  # アプリが送ってきた通知 1 件。Notify の引数から読んだもの。
  record Notification,
    app_name : String,
    # 置き換える通知の番号。0 なら新しい通知である。
    replaces_id : UInt32,
    summary : String,
    body : String,
    # ヒントの desktop-entry。アプリの .desktop ファイルの名前で、無ければ空である。
    desktop_entry : String,
    icon : Notify::Icon? do
    # フィルタとルールが見る識別子。
    #
    # desktop-entry があればそれを使う。アプリが決めて変えない名前だからである。
    # app_name は表示のための名前で、言語の設定で変わるアプリがある。
    def app_id : String
      return desktop_entry unless desktop_entry.empty?
      app_name.empty? ? "unknown" : app_name
    end

    def display_name : String
      return app_name unless app_name.empty?
      desktop_entry.empty? ? "unknown" : desktop_entry
    end

    def to_incoming : Notify::Incoming
      Notify::Incoming.new(
        source: SOURCE_ID, app_id: app_id, app_name: display_name, title: summary, body: body, icon: icon)
    end
  end

  # Notify の呼び出しを Notification へ直す。
  module Parser
    # アイコンとして読むファイルの大きさの上限。
    MAX_ICON_FILE_SIZE = 1024 * 1024

    # 本文に許されている装飾のタグ。XSOverlay には装飾として渡らないので、外して文字だけにする。
    MARKUP   = /<\/?(?:b|i|u|a|img)\b[^>]*>/i
    ENTITIES = {"&amp;" => "&", "&lt;" => "<", "&gt;" => ">", "&quot;" => "\"", "&apos;" => "'"}

    # 引数は susssasa{sv}i の順に、アプリ名、置き換える番号、アイコン、件名、本文、操作、ヒント、表示時間である。
    # この形でなければ nil を返す。
    def self.parse(message : DBus::Message) : Notification?
      return nil unless message.signature == "susssasa{sv}i"
      body = message.body
      return nil unless body.size == 8

      hints = body[6].as_h? || {} of String => DBus::Value
      app_icon = body[2].as_s? || ""
      Notification.new(
        app_name: body[0].as_s? || "",
        replaces_id: body[1].as_i?.try(&.to_u32!) || 0_u32,
        summary: plain(body[3].as_s? || ""),
        body: plain(body[4].as_s? || ""),
        desktop_entry: hints["desktop-entry"]?.try(&.as_s?) || "",
        icon: icon(hints, app_icon),
      )
    end

    # 装飾のタグを外し、文字参照を元の文字へ戻す。
    def self.plain(text : String) : String
      text.gsub(MARKUP, "").gsub(/&(?:amp|lt|gt|quot|apos);/) { |entity| ENTITIES[entity] }.strip
    end

    # 仕様の優先順（image-data、image-path、app_icon）で、PNG にできる最初のものを使う。
    #
    # アイコンの名前（テーマから引くもの）は扱わない。テーマの探索とベクター画像の描画が要り、
    # 得られるのは既定のアイコンとの見た目の差だけである。
    private def self.icon(hints : Hash(String, DBus::Value), app_icon : String) : Notify::Icon?
      {"image-data", "image_data", "icon_data"}.each do |key|
        png = hints[key]?.try { |value| from_pixels(value) }
        return Notify::Icon.base64(Base64.strict_encode(png)) if png
      end
      candidates = [hints["image-path"]?.try(&.as_s?), hints["image_path"]?.try(&.as_s?), app_icon]
      candidates.compact.each do |location|
        png = from_file(location)
        return Notify::Icon.base64(Base64.strict_encode(png)) if png
      end
      nil
    end

    # image-data は (iiibiiay) で、幅、高さ、1 行のバイト数、アルファの有無、1 色のビット数、1 画素の色数、画素である。
    private def self.from_pixels(value : DBus::Value) : Bytes?
      fields = value.as_a?
      return nil unless fields && fields.size == 7

      width, height, rowstride = fields[0].as_i?, fields[1].as_i?, fields[2].as_i?
      bits, channels, data = fields[4].as_i?, fields[5].as_i?, fields[6].as_bytes?
      return nil unless width && height && rowstride && bits && channels && data
      return nil unless {width, height, rowstride, bits, channels}.all? { |number| number.in?(0..Int32::MAX) }

      Png.encode(width.to_i32, height.to_i32, rowstride.to_i32, bits.to_i32, channels.to_i32, data)
    end

    # ファイルの場所（絶対パスか file:// の URI）から PNG を読む。PNG でなければ nil を返す。
    private def self.from_file(location : String) : Bytes?
      path = if location.starts_with?("file://")
               URI.decode(URI.parse(location).path)
             else
               location
             end
      return nil unless path.starts_with?('/') && File.file?(path)
      return nil if File.size(path) > MAX_ICON_FILE_SIZE

      content = File.read(path).to_slice
      content[0, Png::SIGNATURE.size]? == Png::SIGNATURE ? content : nil
    rescue IO::Error | File::Error | URI::Error
      nil
    end
  end
end
