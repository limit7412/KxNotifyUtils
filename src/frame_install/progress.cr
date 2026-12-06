require "./models"

module FrameInstall
  # 画面へ出す進み具合。
  #
  # 手順は別のファイバーで進み、画面は主ループから読む。
  # 画面が手順を直接待つと、その間は設定ウィンドウもトレイも止まる。
  # ここへ出来事を溜め、画面は番号（revision）が変わったときだけ読み直す。
  class Progress
    enum Operation
      Install
      Uninstall
    end

    enum State
      Pending
      Running
      Done
      Failed
    end

    # 出力として残す行数。get.sh の出力は数十行で、それより多いものは端から捨てる。
    MAX_LINES = 200

    getter operation : Operation = Operation::Install
    getter failure : Failure?
    # Frame 版へ渡した共有トークン。保存に失敗したとき、利用者が手で入れるために見せる。
    getter token : String = ""
    getter lines : Array(String) = [] of String
    # 変わるたびに進む番号。画面はこれを見て読み直す。
    getter revision : Int64 = 0_i64
    getter? running : Bool = false
    getter? succeeded : Bool = false

    def initialize
      @states = {} of Step => State
    end

    def state(step : Step) : State
      @states[step]? || State::Pending
    end

    # その操作で通る段階。消す操作は設定へ何も保存しない。
    def steps : Array(Step)
      @operation.install? ? Step.values : [Step::Find, Step::Pair, Step::Install]
    end

    def start(operation : Operation) : Nil
      @operation = operation
      @states.clear
      @lines.clear
      @failure = nil
      @token = ""
      @running = true
      @succeeded = false
      touch
    end

    def apply(event : Event) : Nil
      case event
      in Started  then @states[event.step] = State::Running
      in Finished then @states[event.step] = State::Done
      in Output
        @lines << event.line
        @lines.shift if @lines.size > MAX_LINES
      in Event
        # 抽象型を網羅の対象から外すための枝。具象型は上で尽くしてある。
      end
      touch
    end

    def succeed(token : String = "") : Nil
      @token = token
      @running = false
      @succeeded = true
      touch
    end

    def fail(step : Step, failure : Failure, token : String = "") : Nil
      @states[step] = State::Failed
      @failure = failure
      @token = token
      @running = false
      touch
    end

    private def touch : Nil
      @revision += 1
    end
  end
end
