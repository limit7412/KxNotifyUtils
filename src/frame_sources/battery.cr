require "log"

# Frame 版が自分で出す通知の元。
module FrameSources
  record BatteryReading, percent : Int32, charging : Bool

  abstract class BatteryReader
    # 今の残量。読めなければ nil を返す。
    abstract def read : BatteryReading?
  end

  # Linux の /sys/class/power_supply から本体のバッテリーを読む実装。
  #
  # 本体のバッテリーは type が Battery で、scope が Device でないものである。
  # scope が Device のものは、つないだ周辺機器（コントローラーなど）のバッテリーを表す。
  class SysfsBatteryReader < BatteryReader
    ROOT = "/sys/class/power_supply"

    def initialize(@root : String = ROOT)
    end

    def read : BatteryReading?
      directory = battery_directory
      return nil unless directory

      percent = value(directory, "capacity").try(&.to_i?)
      return nil unless percent

      # Full と Not charging は、電源につないでいて減らない状態である。知らせる対象にしない。
      status = value(directory, "status") || ""
      BatteryReading.new(percent.clamp(0, 100), status != "Discharging")
    end

    private def battery_directory : String?
      return nil unless Dir.exists?(@root)

      Dir.children(@root).sort!.map { |name| File.join(@root, name) }.find do |directory|
        value(directory, "type") == "Battery" &&
          value(directory, "scope") != "Device" &&
          File.exists?(File.join(directory, "capacity"))
      end
    end

    private def value(directory : String, name : String) : String?
      path = File.join(directory, name)
      return nil unless File.exists?(path)

      File.read(path).strip.presence
    rescue IO::Error
      nil
    end
  end

  # 残量の下がり方を見て、知らせるべきときを決める。
  #
  # 知らせるのは、放電中にしきい値を下へまたいだときだけである。
  # 同じ段階にいる間は繰り返さない。しきい値の付近で残量が上下しても知らせ直さないよう、
  # 段階を戻すのは、充電を始めたときか、しきい値より HYSTERESIS だけ上へ戻ったときにする。
  class BatteryMonitor
    enum Level
      Normal
      Low
      Critical
    end

    record Notice, level : Level, percent : Int32

    HYSTERESIS = 5

    getter last : BatteryReading?

    # last には、作り直す前に読んだ残量を渡せる。次に読むまでの表示に使うだけで、判断には使わない。
    def initialize(@reader : BatteryReader, @low : Int32, @critical : Int32, @last : BatteryReading? = nil)
      @level = Level::Normal
    end

    def poll : Notice?
      reading = @reader.read
      @last = reading
      return nil unless reading

      if reading.charging
        @level = Level::Normal
        return nil
      end

      target = level_of(reading.percent)
      if target > @level
        @level = target
        return Notice.new(target, reading.percent)
      end

      @level = target if target < @level && reading.percent >= threshold(@level) + HYSTERESIS
      nil
    end

    private def level_of(percent : Int32) : Level
      return Level::Critical if percent <= @critical
      return Level::Low if percent <= @low
      Level::Normal
    end

    private def threshold(level : Level) : Int32
      level.critical? ? @critical : @low
    end
  end
end
