require "../notify/template_message_builder"
require "./models"

module DesktopNotification
  # デスクトップの通知の Incoming から Notify::Message を組み立てる。
  # 整形は共通の TemplateMessageBuilder のままで、このソースに固有の整形は無い。
  class MessageBuilder < Notify::TemplateMessageBuilder
    def source_id : String
      SOURCE_ID
    end
  end
end
