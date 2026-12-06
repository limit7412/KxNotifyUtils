require "./models"

module Dashboard
  # PC 版の、ある時点の状態。
  record PcState,
    version : String,
    sink : Sink,
    relay : Relay,
    # システムヘルスの計測値。監視していなければ nil。
    health : Health?,
    recent : Array(PcRecent) do
    # 通知をいまどこへ送るか。
    enum Sink
      # 通知先を無効にしている。
      Disabled
      # PC の XSOverlay へ WebSocket で送る。接続できている。
      PcConnected
      # PC の XSOverlay へ WebSocket で送る。接続できていない。
      PcDisconnected
      # PC の XSOverlay へ UDP で送る。届くかどうかは分からない。
      PcUdp
      # Frame 版の中継へ送る。接続できている。
      FrameRelay
      # Frame の XSOverlay へ UDP で送る。届くかどうかは分からない。
      FrameUdp
    end

    # 通知を中継しているか。
    enum Relay
      Running
      # 利用者が一時停止している。
      Paused
      # 睡眠中のため止めている。
      Sleeping
    end

    # 計測値。取れていない項目は nil。
    record Health, memory_percent : Int32?, gpu_temperature : Int32?
  end

  # PC 版が中継した通知 1 件。
  # body は本文、id は履歴の中で通知を見分ける番号である。番号が 0 の通知は、内容のページを開けない。
  record PcRecent, at : Time, app : String, title : String, delivered : Bool, body : String = "", id : Int64 = 0_i64

  # PC 版の状態を、画面へ出す内容へ直す。
  #
  # 札は通知の送り先、中継、システムヘルスの順に並べる。
  # Frame 版（frame_presenter.cr）と札の中身は違うが、画面の作りは同じである。
  class PcPresenter
    def initialize(@translate : Proc(String, Hash(String, String), String))
    end

    def snapshot(state : PcState) : Snapshot
      Snapshot.new(
        version: state.version,
        cards: [sink(state.sink), relay(state.relay), health(state.health)],
        note: "",
        rows: state.recent.map { |entry| row(entry) },
      )
    end

    private def t(key : String, vars = {} of String => String) : String
      @translate.call(key, vars)
    end

    # UDP で送る間は、届いたかどうかを確かめる手段が無い。良し悪しを付けずに出す。
    private def sink(sink : PcState::Sink) : Card
      value, tone = case sink
                    in .disabled?        then {t("dashboard.sink.disabled"), Tone::Muted}
                    in .pc_connected?    then {t("dashboard.sink.pc_connected"), Tone::Ok}
                    in .pc_disconnected? then {t("dashboard.sink.pc_disconnected"), Tone::Ng}
                    in .pc_udp?          then {t("dashboard.sink.pc_udp"), Tone::Muted}
                    in .frame_relay?     then {t("dashboard.sink.frame_relay"), Tone::Ok}
                    in .frame_udp?       then {t("dashboard.sink.frame_udp"), Tone::Muted}
                    end
      Card.new(t("dashboard.sink.title"), value, tone)
    end

    private def relay(relay : PcState::Relay) : Card
      value, tone = case relay
                    in .running?  then {t("dashboard.relay.running"), Tone::Ok}
                    in .paused?   then {t("dashboard.relay.paused"), Tone::Warn}
                    in .sleeping? then {t("dashboard.relay.sleeping"), Tone::Warn}
                    end
      Card.new(t("dashboard.relay.title"), value, tone)
    end

    # 計測値は見るためだけに出す。しきい値を超えたかどうかは通知で知らせるので、ここでは良し悪しを付けない。
    private def health(health : PcState::Health?) : Card
      title = t("dashboard.health.title")
      return Card.new(title, t("dashboard.health.stopped"), Tone::Muted) unless health

      parts = [] of String
      health.memory_percent.try { |value| parts << t("dashboard.health.memory", {"value" => value.to_s}) }
      health.gpu_temperature.try { |value| parts << t("dashboard.health.gpu", {"value" => value.to_s}) }
      return Card.new(title, t("dashboard.health.unknown"), Tone::Muted) if parts.empty?

      Card.new(title, parts.join(t("dashboard.health.separator")), Tone::Accent)
    end

    # 通知先が受け取らなかった通知は、アプリ名の色を変えて見分けられるようにする。
    private def row(entry : PcRecent) : Row
      Row.new(
        entry.at, entry.app, entry.delivered ? Tone::Accent : Tone::Ng, entry.title,
        entry.id.zero? ? "" : entry.id.to_s, entry.body)
    end
  end
end
