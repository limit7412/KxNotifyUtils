require "../spec_helper"
require "../../src/frame/standby"
require "file_utils"

private def with_standby_proc(&)
  root = File.tempname("standby")
  Dir.mkdir_p(File.join(root, "proc", "sys", "kernel", "random"))
  File.write(File.join(root, "proc", "sys", "kernel", "random", "boot_id"), "boot-a\n")
  begin
    yield File.join(root, "proc"), File.join(root, "state", "standby.json")
  ensure
    FileUtils.rm_rf(root)
  end
end

private def add_standby_process(proc_directory : String, pid : Int32, exe : String, start_time : Int32 = 100) : Nil
  directory = File.join(proc_directory, pid.to_s)
  Dir.mkdir_p(directory)
  File.symlink(exe, File.join(directory, "exe"))
  fields = ["S"] + Array.new(18, "0") + [start_time.to_s, "0"]
  File.write(File.join(directory, "stat"), "#{pid} (#{File.basename(exe)} x) #{fields.join(' ')}")
end

private def remove_standby_process(proc_directory : String, pid : Int32) : Nil
  FileUtils.rm_rf(File.join(proc_directory, pid.to_s))
end

describe Frame::Standby do
  it "休みに入る前は休んでいない" do
    with_standby_proc do |proc_directory, path|
      standby = Frame::Standby.new(path, proc_directory)
      standby.active?.should be_false
      standby.check.should be_false
    end
  end

  it "同じ vrserver が動いている間は休み続ける" do
    with_standby_proc do |proc_directory, path|
      add_standby_process(proc_directory, 1200, "/opt/steamvr/bin/linuxarm64/vrserver")
      standby = Frame::Standby.new(path, proc_directory)
      standby.enter
      now = Time.instant
      standby.check(now).should be_true
      standby.check(now + 10.seconds).should be_true
      File.exists?(path).should be_true
    end
  end

  it "vrserver がいなくなったら休みを終え、記録を消す" do
    with_standby_proc do |proc_directory, path|
      add_standby_process(proc_directory, 1200, "/opt/steamvr/bin/linuxarm64/vrserver")
      standby = Frame::Standby.new(path, proc_directory)
      standby.enter
      remove_standby_process(proc_directory, 1200)
      standby.check.should be_false
      standby.active?.should be_false
      File.exists?(path).should be_false
    end
  end

  it "同じ番号でも起動時刻が違えば、別の vrserver とみる" do
    with_standby_proc do |proc_directory, path|
      add_standby_process(proc_directory, 1200, "/opt/steamvr/bin/linuxarm64/vrserver", 100)
      standby = Frame::Standby.new(path, proc_directory)
      standby.enter
      remove_standby_process(proc_directory, 1200)
      add_standby_process(proc_directory, 1200, "/opt/steamvr/bin/linuxarm64/vrserver", 900)
      standby.check.should be_false
    end
  end

  it "Frame を起動し直したら休みを終える" do
    with_standby_proc do |proc_directory, path|
      add_standby_process(proc_directory, 1200, "/opt/steamvr/bin/linuxarm64/vrserver")
      Frame::Standby.new(path, proc_directory).enter
      File.write(File.join(proc_directory, "sys", "kernel", "random", "boot_id"), "boot-b\n")
      Frame::Standby.new(path, proc_directory).check.should be_false
    end
  end

  it "常駐が再起動しても、同じ vrserver なら休み続ける" do
    with_standby_proc do |proc_directory, path|
      add_standby_process(proc_directory, 1200, "/opt/steamvr/bin/linuxarm64/vrserver")
      Frame::Standby.new(path, proc_directory).enter
      restarted = Frame::Standby.new(path, proc_directory)
      restarted.active?.should be_true
      restarted.check.should be_true
    end
  end

  it "記録を消されたら休みを終える" do
    with_standby_proc do |proc_directory, path|
      add_standby_process(proc_directory, 1200, "/opt/steamvr/bin/linuxarm64/vrserver")
      standby = Frame::Standby.new(path, proc_directory)
      standby.enter
      Frame::Standby.clear(path)
      standby.check.should be_false
    end
  end

  it "確かめるのは間隔ごとにする" do
    with_standby_proc do |proc_directory, path|
      add_standby_process(proc_directory, 1200, "/opt/steamvr/bin/linuxarm64/vrserver")
      standby = Frame::Standby.new(path, proc_directory)
      standby.enter
      now = Time.instant
      standby.check(now).should be_true
      remove_standby_process(proc_directory, 1200)
      standby.check(now + 100.milliseconds).should be_true
      standby.check(now + Frame::Standby::CHECK_INTERVAL).should be_false
    end
  end

  it "vrserver でないプロセスは見ない" do
    with_standby_proc do |proc_directory, path|
      add_standby_process(proc_directory, 1200, "/opt/steamvr/bin/linuxarm64/vrserver")
      standby = Frame::Standby.new(path, proc_directory)
      standby.enter
      add_standby_process(proc_directory, 1300, "/opt/steamvr/bin/linuxarm64/vrcompositor")
      standby.check.should be_true
    end
  end
end
