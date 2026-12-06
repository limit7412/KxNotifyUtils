require "./i18n"
require "../frame_install/progress"

module Runtime
  # Frame へのインストールのウィンドウに出す文言を、進み具合から組み立てる。
  #
  # ウィンドウ（frame_install_window.cr）から分けてあるのは、libui-ng を読み込まずに spec から確かめるためである。
  module FrameInstallTexts
    STEP_KEYS = {
      FrameInstall::Step::Find    => "frame_install.step.find",
      FrameInstall::Step::Pair    => "frame_install.step.pair",
      FrameInstall::Step::Install => "frame_install.step.install",
      FrameInstall::Step::Save    => "frame_install.step.save",
    }

    STATE_KEYS = {
      FrameInstall::Progress::State::Pending => "frame_install.state.pending",
      FrameInstall::Progress::State::Running => "frame_install.state.running",
      FrameInstall::Progress::State::Done    => "frame_install.state.done",
      FrameInstall::Progress::State::Failed  => "frame_install.state.failed",
    }

    # 段階 1 つの表示。
    def self.step_text(step : FrameInstall::Step, state : FrameInstall::Progress::State) : String
      I18n.t("frame_install.step_line", {
        "step"  => I18n.t(STEP_KEYS[step]),
        "state" => I18n.t(STATE_KEYS[state]),
      })
    end

    def self.failure_key(failure : FrameInstall::Failure) : String
      "frame_install.failure.#{failure.to_s.underscore}"
    end

    # 下に出す 1 文。失敗の理由と次の手、または結末を伝える。
    def self.status_text(progress : FrameInstall::Progress) : String
      if failure = progress.failure
        return I18n.t(failure_key(failure))
      end
      return I18n.t("frame_install.status.running") if progress.running?
      return I18n.t("frame_install.status.idle") unless progress.succeeded?

      I18n.t(progress.operation.install? ? "frame_install.status.installed" : "frame_install.status.uninstalled")
    end
  end
end
