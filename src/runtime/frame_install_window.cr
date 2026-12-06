require "log"
require "uing"
require "./i18n"
require "./frame_install_texts"
require "../frame_install/progress"

module Runtime
  # Frame 版を PC から入れるウィンドウ。
  #
  # 手順そのものは frame_install が持ち、ここは進み具合を映すだけである。
  # 設定ウィンドウのタブにはしていない。設定ウィンドウは下書きと保存のボタンを持つ編集の画面であり、
  # 押した時点で Frame へ変更が入るこの操作を並べると、保存を押すまで何も起きない他の欄と扱いが食い違う。
  class FrameInstallWindow
    Log = ::Log.for("runtime")

    REFRESH_INTERVAL = 200.milliseconds

    # 押されたときに呼ぶ。引数は入力欄のホストである。
    property on_install : String -> Nil = ->(_host : String) { }
    property on_uninstall : String -> Nil = ->(_host : String) { }

    # default_host は入力欄の初期値を、one_liner は Frame の端末へ貼る 1 行を返す。
    # どちらも開くたびに読み直す。設定は開いている間にも変わるためである。
    def initialize(
      @progress : FrameInstall::Progress,
      @default_host : -> String,
      @one_liner : String -> String,
    )
      @window = nil.as(UIng::Window?)
      @visible = false
      @host = nil.as(UIng::Entry?)
      @install_button = nil.as(UIng::Button?)
      @uninstall_button = nil.as(UIng::Button?)
      @step_labels = {} of FrameInstall::Step => UIng::Label
      @status = nil.as(UIng::Label?)
      @log = nil.as(UIng::MultilineEntry?)
      @command = nil.as(UIng::Entry?)
      @shown_revision = -1_i64
      @next_refresh = Time.instant
    end

    def open : Nil
      window = @window ||= build_window
      # 動いている最中に開き直したときは、入力欄を書き換えない。
      @host.try(&.text=(@default_host.call)) unless @progress.running?
      render
      window.show
      @visible = true
    end

    def open? : Bool
      @visible
    end

    # 主ループから呼ぶ。表示している間だけ、進み具合が変わっていれば映し直す。
    def tick(now : Time::Instant = Time.instant) : Nil
      return unless @visible
      return if now < @next_refresh

      @next_refresh = now + REFRESH_INTERVAL
      render if @progress.revision != @shown_revision
    end

    private def build_window : UIng::Window
      window = UIng::Window.new(I18n.t("frame_install.window_title"), 720, 640, false)
      window.margined = true

      root = UIng::Box.new(:vertical, padded: true)
      root.append(UIng::Label.new(I18n.t("frame_install.note")), false)
      root.append(build_target, false)
      root.append(UIng::Separator.new(:horizontal), false)

      FrameInstall::Step.each do |step|
        label = UIng::Label.new("")
        @step_labels[step] = label
        root.append(label, false)
      end

      status = UIng::Label.new("")
      @status = status
      root.append(status, false)

      log = UIng::MultilineEntry.new
      log.read_only = true
      @log = log
      root.append(log, true)

      root.append(UIng::Separator.new(:horizontal), false)
      root.append(UIng::Label.new(I18n.t("frame_install.manual_note")), false)
      command = UIng::Entry.new
      command.read_only = true
      @command = command
      root.append(command, false)

      root.append(build_footer(window), false)

      window.child = root
      window.on_closing do
        close(window)
        false
      end
      window
    end

    private def build_target : UIng::Box
      row = UIng::Box.new(:horizontal, padded: true)
      row.append(UIng::Label.new(I18n.t("frame_install.host")), false)

      host = UIng::Entry.new
      @host = host
      row.append(host, true)

      install = UIng::Button.new(I18n.t("frame_install.install"))
      install.on_clicked { @on_install.call(host.text.to_s.strip) }
      @install_button = install
      row.append(install, false)

      uninstall = UIng::Button.new(I18n.t("frame_install.uninstall"))
      uninstall.on_clicked { @on_uninstall.call(host.text.to_s.strip) }
      @uninstall_button = uninstall
      row.append(uninstall, false)
      row
    end

    private def build_footer(window : UIng::Window) : UIng::Box
      footer = UIng::Box.new(:horizontal, padded: true)
      footer.append(UIng::Label.new(""), true)
      close = UIng::Button.new(I18n.t("settings.footer.close"))
      close.on_clicked { close(window) }
      footer.append(close, false)
      footer
    end

    # 破棄せず隠す。手順は閉じても進み、開き直せば続きが見える。
    private def close(window : UIng::Window) : Nil
      window.hide
      @visible = false
    end

    private def render : Nil
      @shown_revision = @progress.revision
      steps = @progress.steps
      @step_labels.each do |step, label|
        # 消す操作では通らない段階を空にする。行ごと消すと、操作を切り替えるたびに下の欄が動く。
        text = steps.includes?(step) ? FrameInstallTexts.step_text(step, @progress.state(step)) : ""
        label.text = text unless label.text == text
      end

      @status.try(&.text=(FrameInstallTexts.status_text(@progress)))

      # 同じ内容なら書き直さない。書き直すと読んでいる途中のスクロール位置が先頭へ戻る。
      text = @progress.lines.join("\n")
      @log.try { |log| log.text = text unless log.text == text }

      command = @one_liner.call(@progress.token)
      @command.try { |entry| entry.text = command unless entry.text == command }

      [@install_button, @uninstall_button].each do |button|
        button.try { |target| @progress.running? ? target.disable : target.enable }
      end
    end
  end
end
