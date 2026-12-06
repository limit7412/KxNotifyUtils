require "../../src/notify/models"
require "../../src/notify/repository"
require "../../src/win_notification/models"
require "../../src/win_notification/repository"
require "../../src/service_status/models"
require "../../src/service_status/repository"

# 単体テスト用の差し替え実装。
# 外部境界をこれらに置き換えることで、usecase を実 XSOverlay にも実通知にも触れず検証できる。
module Fakes
  class Source < Notify::SourceRepository
    property batches : Array(Array(Notify::Incoming))
    property interval : Time::Span
    property ready : Bool = true
    getter poll_count : Int32 = 0
    getter started : Bool = false

    def initialize(@id : String, @batches : Array(Array(Notify::Incoming)) = [] of Array(Notify::Incoming), @interval : Time::Span = 1.millisecond)
    end

    def source_id : String
      @id
    end

    def poll_interval : Time::Span
      @interval
    end

    def ready? : Bool
      @ready
    end

    def start : Nil
      @started = true
    end

    def poll_new : Array(Notify::Incoming)
      @poll_count += 1
      @batches.shift? || [] of Notify::Incoming
    end
  end

  # poll_new が必ず例外を投げるソース。1 つのソースの失敗が他へ波及しないことの確認に使う。
  class BrokenSource < Notify::SourceRepository
    def initialize(@id : String)
    end

    def source_id : String
      @id
    end

    def poll_interval : Time::Span
      1.millisecond
    end

    def poll_new : Array(Notify::Incoming)
      raise "ポーリングに失敗した"
    end
  end

  class Sink < Notify::PostRepository
    getter sent : Array(Notify::Message) = [] of Notify::Message
    property fail : Bool = false
    property raise_on_send : Bool = false
    # 送信のたびに呼ぶフック。送信の途中で状態が変わる場面を作るために使う。
    property on_send : Proc(Nil) = -> { }

    def initialize(@id : String)
    end

    def sink_id : String
      @id
    end

    def send_message(message : Notify::Message) : Bool
      @on_send.call
      raise "送信に失敗した" if @raise_on_send
      return false if @fail
      @sent << message
      true
    end
  end

  # 睡眠中かを外から切り替えられる SleepGate。
  class SleepGate < Notify::SleepGate
    property sleeping : Bool = false

    def sleeping? : Bool
      @sleeping
    end
  end

  class Icons < Notify::IconRepository
    property files : Hash(String, String) = {} of String => String

    def load_png_base64(path : String) : String?
      @files[path]?
    end
  end

  # NVML を持たない SystemHealth::NvmlReader 実装。sample を書き換えると、次の read からそれを返す。
  class NvmlReader < SystemHealth::NvmlReader
    property sample : SystemHealth::NvmlSample
    property start_error : String? = nil
    getter intervals : Array(Time::Span) = [] of Time::Span
    getter stop_count : Int32 = 0

    def initialize(@sample : SystemHealth::NvmlSample = SystemHealth::NvmlSample.new(SystemHealth::NvmlSample::State::Stopped))
    end

    def start(interval : Time::Span) : Nil
      if message = @start_error
        raise message
      end
      @intervals << interval
    end

    def stop : Nil
      @stop_count += 1
    end

    def read : SystemHealth::NvmlSample
      @sample
    end

    def last_error : String
      "nvml.dll was not found"
    end
  end

  # 累計を決め打ちで返す SystemHealth::PageFaultReader 実装。nil を入れると取れなかったことにする。
  class PageFaultReader < SystemHealth::PageFaultReader
    property count : UInt32?

    def initialize(@count : UInt32? = 0_u32)
    end

    def read : UInt32?
      @count
    end
  end

  # 計測値を決め打ちで返す SystemHealth::MetricProvider 実装。
  # values を書き換えると、次の取得からその値を返す。error を入れると取得で例外を出す。
  class MetricProvider < SystemHealth::MetricProvider
    property values : Hash(String, Float64)
    property error : String? = nil
    property start_error : String? = nil
    getter sample_count : Int32 = 0
    getter intervals : Array(Time::Span) = [] of Time::Span
    getter stop_count : Int32 = 0

    def initialize(@id : String = "memory", @values : Hash(String, Float64) = {} of String => Float64)
    end

    def start(interval : Time::Span) : Nil
      if message = @start_error
        raise message
      end
      @intervals << interval
    end

    def stop : Nil
      @stop_count += 1
    end

    def provider_id : String
      @id
    end

    def sample(samples : Hash(String, Float64)) : Nil
      @sample_count += 1
      if message = @error
        raise message
      end
      samples.merge!(@values)
    end
  end

  # 配信 JSON を持たない ServiceStatus::FeedClient 実装。
  # 応答を順に返す。尽きたら「変わっていない」を返す。
  class FeedClient < ServiceStatus::FeedClient
    property responses : Array(ServiceStatus::Response)
    getter urls : Array(String) = [] of String
    getter reset_count : Int32 = 0

    def initialize(@responses : Array(ServiceStatus::Response) = [] of ServiceStatus::Response)
    end

    def fetch(url : String) : ServiceStatus::Response
      @urls << url
      @responses.shift? || ServiceStatus::Response.not_modified
    end

    def reset : Nil
      @reset_count += 1
    end
  end

  class ShimClient < WinNotification::ShimClient
    property responses : Array(String)
    property status : WinNotification::AccessStatus = WinNotification::AccessStatus::Allowed
    # 真にすると access_status が ShimError を上げる。シムの呼び出しが失敗した状況を作る。
    property fail_access_status : Bool = false
    getter opened : Bool = false

    def initialize(@responses : Array(String) = [] of String)
    end

    def open : Nil
      @opened = true
    end

    def close : Nil
      @opened = false
    end

    def access_status : WinNotification::AccessStatus
      raise WinNotification::ShimError.new("シムの呼び出しに失敗した") if @fail_access_status
      @status
    end

    def request_access : WinNotification::AccessStatus
      @status
    end

    def fetch_json : String
      @responses.shift? || %({"notifications": []})
    end
  end
end

require "../../src/config/repository"
require "../../src/steamvr/repository"

module Fakes
  # ファイルを持たない Config::Repository 実装。
  class ConfigRepository < Config::Repository
    property stored : String?
    property existing_files : Array(String) = [] of String
    # PNG として扱うファイル。指定が無ければ existing_files をすべて PNG とみなす。
    property png_files : Array(String)? = nil
    property save_count : Int32 = 0
    # 更新時刻。外部からの編集を真似るために手で進める（issue #15）。
    property modified : Time? = Time.unix(0)
    # load が失敗する状況を真似る。
    property unreadable : Bool = false
    # save が失敗する状況を真似る。読み取り専用や容量不足にあたる。
    property unwritable : Bool = false

    def initialize(@stored : String? = nil)
    end

    def path : String
      "(memory)"
    end

    def exists? : Bool
      !@stored.nil?
    end

    def load : Config::Root
      raise JSON::ParseException.new("壊れている", 1, 1) if @unreadable
      root = Config::Root.from_json(@stored || "{}")
      if json = @edit_after_next_load
        @edit_after_next_load = nil
        edit_externally(json)
      end
      root
    end

    def save(root : Config::Root) : Nil
      raise File::Error.new("書けない", file: path) if @unwritable
      @stored = root.to_json
      @save_count += 1
      # 書き出せば更新時刻も進む。
      @modified = @modified.try(&.+(1.second))
    end

    # 外部エディタでの編集を真似る。中身と更新時刻の両方を変える。
    def edit_externally(json : String) : Nil
      @stored = json
      @modified = @modified.try(&.+(1.second))
    end

    def file_exists?(path : String) : Bool
      @existing_files.includes?(path)
    end

    def png_file?(path : String) : Bool
      if files = @png_files
        files.includes?(path)
      else
        @existing_files.includes?(path)
      end
    end

    # 読み込みが終わった直後に外部から編集される状況を真似る。
    # 読んだ内容と更新時刻が食い違う隙間の確認に使う（issue #15）。
    property edit_after_next_load : String? = nil

    # 更新時刻を読んだ直後に外部から編集される状況を真似る。
    # 読み取りと書き出しの隙間を突く編集の確認に使う（issue #15）。
    property edit_after_next_check : String? = nil

    def modified_at : Time?
      current = @modified
      if json = @edit_after_next_check
        @edit_after_next_check = nil
        edit_externally(json)
      end
      current
    end
  end

  class SteamVRRepository < SteamVR::Repository
    property opened : Bool = true
    property auto_launch : Bool = false
    property quit : Bool = false
    property added_manifests : Array(String) = [] of String
    property removed_manifests : Array(String) = [] of String
    property acknowledged : Bool = false
    property fail_add : Bool = false
    property fail_remove : Bool = false
    property fail_set_auto_launch : Bool = false
    property hmd_names : Array(String) = [] of String

    def open : Bool
      @opened = true
    end

    def close : Nil
      @opened = false
    end

    def opened? : Bool
      @opened
    end

    def add_application_manifest(manifest_path : String) : Bool
      return false if @fail_add
      @added_manifests << manifest_path
      true
    end

    def remove_application_manifest(manifest_path : String) : Bool
      return false if @fail_remove
      @removed_manifests << manifest_path
      true
    end

    def set_auto_launch(app_key : String, enabled : Bool) : Bool
      return false if @fail_set_auto_launch
      @auto_launch = enabled
      true
    end

    def auto_launch?(app_key : String) : Bool
      @auto_launch
    end

    def quit_requested? : Bool
      @quit
    end

    def acknowledge_quit : Nil
      @acknowledged = true
    end
  end

  class ManifestStore < SteamVR::ManifestStore
    property files : Hash(String, String) = {} of String => String
    # 真にすると delete が例外を上げる。ファイルがロックされている状況を作る。
    property fail_delete : Bool = false

    def write(path : String, content : String) : Nil
      @files[path] = content
    end

    def delete(path : String) : Nil
      raise File::Error.new("消せなかった", file: path) if @fail_delete
      @files.delete(path)
    end

    def exists?(path : String) : Bool
      @files.has_key?(path)
    end
  end
end
