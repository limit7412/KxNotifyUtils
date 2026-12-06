require "../spec_helper"
require "../../src/frame_install/progress"
require "../../src/runtime/frame_install_texts"

describe FrameInstall::Progress do
  it "出来事を段階の状態へ映し、変わるたびに番号を進める" do
    progress = FrameInstall::Progress.new
    progress.start(FrameInstall::Progress::Operation::Install)
    before = progress.revision

    progress.apply(FrameInstall::Started.new(FrameInstall::Step::Find))
    progress.state(FrameInstall::Step::Find).running?.should be_true
    progress.apply(FrameInstall::Finished.new(FrameInstall::Step::Find))
    progress.state(FrameInstall::Step::Find).done?.should be_true
    progress.state(FrameInstall::Step::Pair).pending?.should be_true
    progress.apply(FrameInstall::Output.new("行"))
    progress.lines.should eq ["行"]

    progress.revision.should eq before + 3
    progress.running?.should be_true
  end

  it "失敗した段階と理由を持つ" do
    progress = FrameInstall::Progress.new
    progress.start(FrameInstall::Progress::Operation::Install)
    progress.fail(FrameInstall::Step::Pair, FrameInstall::Failure::PairingRefused)

    progress.state(FrameInstall::Step::Pair).failed?.should be_true
    progress.failure.should eq FrameInstall::Failure::PairingRefused
    progress.running?.should be_false
    progress.succeeded?.should be_false
  end

  it "始め直すと前の結果を消す" do
    progress = FrameInstall::Progress.new
    progress.start(FrameInstall::Progress::Operation::Install)
    progress.apply(FrameInstall::Output.new("行"))
    progress.fail(FrameInstall::Step::Install, FrameInstall::Failure::InstallFailed, "token")

    progress.start(FrameInstall::Progress::Operation::Uninstall)
    progress.lines.should be_empty
    progress.failure.should be_nil
    progress.token.should eq ""
    progress.state(FrameInstall::Step::Install).pending?.should be_true
  end

  it "消す操作は保存の段階を通らない" do
    progress = FrameInstall::Progress.new
    progress.start(FrameInstall::Progress::Operation::Uninstall)
    progress.steps.should_not contain(FrameInstall::Step::Save)
    progress.start(FrameInstall::Progress::Operation::Install)
    progress.steps.should contain(FrameInstall::Step::Save)
  end

  it "出力は決めた行数までしか持たない" do
    progress = FrameInstall::Progress.new
    (FrameInstall::Progress::MAX_LINES + 5).times { |index| progress.apply(FrameInstall::Output.new(index.to_s)) }
    progress.lines.size.should eq FrameInstall::Progress::MAX_LINES
    progress.lines.first.should eq "5"
  end
end

describe Runtime::FrameInstallTexts do
  # 失敗の理由を足したのに文言を足し忘れると、画面にキー名がそのまま出る。
  it "どの失敗の理由にも文言がある" do
    FrameInstall::Failure.each do |failure|
      key = Runtime::FrameInstallTexts.failure_key(failure)
      Runtime::I18n.t(key).should_not eq(key)
    end
  end

  it "どの段階と状態にも文言がある" do
    FrameInstall::Step.each do |step|
      FrameInstall::Progress::State.each do |state|
        Runtime::FrameInstallTexts.step_text(step, state).should_not contain("frame_install.")
      end
    end
  end

  it "結末に応じた 1 文を返す" do
    progress = FrameInstall::Progress.new
    Runtime::FrameInstallTexts.status_text(progress).should eq Runtime::I18n.t("frame_install.status.idle")

    progress.start(FrameInstall::Progress::Operation::Install)
    Runtime::FrameInstallTexts.status_text(progress).should eq Runtime::I18n.t("frame_install.status.running")

    progress.succeed
    Runtime::FrameInstallTexts.status_text(progress).should eq Runtime::I18n.t("frame_install.status.installed")

    progress.start(FrameInstall::Progress::Operation::Uninstall)
    progress.fail(FrameInstall::Step::Find, FrameInstall::Failure::NoDevkitService)
    Runtime::FrameInstallTexts.status_text(progress).should eq(
      Runtime::I18n.t("frame_install.failure.no_devkit_service"))
  end
end
