require "json"
require "log"
require "../config/models"
require "./repository"

# SteamVR 連携コンテキスト。
module SteamVR
  # 登録解除の結果。
  #
  # 自動起動の無効化とマニフェストの登録解除は別々の操作で、片方だけ通ることがある。
  # 成否の 2 値にまとめると、呼び出し側は「自動起動を無効にできた」事実を設定へ残せない。
  enum UnregisterResult
    # 両方できた。
    Succeeded
    # 自動起動は無効にできたが、マニフェストの登録解除に失敗した。
    AutoLaunchOnly
    # 自動起動を無効にできなかった。
    Failed
  end

  # 毎起動時の同期の結果。
  #
  # 「何もしなくてよかった」と「やり直す必要があったが失敗した」を分ける。
  # 一緒にすると、呼び出し側は失敗を知れないまま再試行の機会を失う。
  enum SyncOutcome
    # 記録と実状態が合っており、何もしていない。
    UpToDate
    # 登録し直した。section を設定へ書き戻す。
    Reregistered
    # 登録し直す必要があったが失敗した。あとでやり直す。
    Failed
  end

  struct SyncResult
    getter outcome : SyncOutcome
    # 設定へ書き戻す内容。Reregistered のときだけ持つ。
    getter section : ::Config::SteamVRSection?

    def initialize(@outcome : SyncOutcome, @section : ::Config::SteamVRSection? = nil)
    end
  end

  # スタートアップ登録と終了イベントの処理（仕様書 4.5 節）。
  class Usecase
    Log = ::Log.for("steamvr")

    APP_KEY = "kairo.kxnotifyutils"

    # Steam Frame の HMD が名乗る文字列。大文字と小文字は区別しない。
    #
    # PC の XSOverlay は、Frame をつないだときの HMD を「deckard mp」と記録していた。
    # deckard は Frame の開発時の名前である。
    # どの項目にこの名前が入るかは確かめられていないため、hmd_names が返す全項目を見る。
    # 製品名で名乗る版に備えて、steam frame も受ける。
    FRAME_HMD_PATTERN = /deckard|steam\s*frame/i

    def initialize(
      @repository : Repository,
      @store : ManifestStore,
      @manifest_path : String,
      @exe_path : String,
    )
      @logged_hmd_names = nil.as(Array(String)?)
    end

    # いまつながっている HMD が Steam Frame か。
    # 通知の送り先を決めるために、通知のたびに呼ばれる。
    def frame_hmd? : Bool
      return false unless @repository.opened?

      names = @repository.hmd_names
      frame = names.any?(&.matches?(FRAME_HMD_PATTERN))
      # 判定を誤ったときに、HMD が何と名乗っていたかをログから追えるようにする。
      # 通知のたびに書くとログが埋まるので、変わったときだけ書く。
      unless @logged_hmd_names == names
        @logged_hmd_names = names
        Log.info { "HMD: #{names.empty? ? "不明" : names.join(" / ")} (Steam Frame: #{frame})" }
      end
      frame
    end

    # vrmanifest の内容を組み立てる。
    # 配布物には含めず、起動時に解決した実行ファイルの絶対パスを埋めて書き出す。
    def self.build_manifest(exe_path : String) : String
      JSON.build(indent: 2) do |json|
        json.object do
          json.field "source", "builtin"
          json.field "applications" do
            json.array do
              json.object do
                json.field "app_key", APP_KEY
                json.field "launch_type", "binary"
                json.field "binary_path_windows", exe_path
                json.field "is_dashboard_overlay", true
                json.field "strings" do
                  json.object do
                    json.field "en_us" do
                      json.object do
                        json.field "name", "KxNotifyUtils"
                        json.field "description", "Relays notifications to XSOverlay."
                      end
                    end
                    json.field "ja_jp" do
                      json.object do
                        json.field "name", "KxNotifyUtils"
                        json.field "description", "通知を XSOverlay に中継します。"
                      end
                    end
                  end
                end
              end
            end
          end
        end
      end
    end

    # 実行ファイルが移動したかを、前回登録時のパスとの比較で判定する。
    def moved?(section : ::Config::SteamVRSection) : Bool
      section.last_exe_path != @exe_path
    end

    # 登録。vrmanifest を生成してから OpenVR へ登録し、自動起動を有効にする。
    def register : Bool
      return false unless @repository.opened?

      @store.write(@manifest_path, self.class.build_manifest(@exe_path))
      unless @repository.add_application_manifest(@manifest_path)
        Log.error { "vrmanifest の登録に失敗した: #{@manifest_path}" }
        return false
      end
      unless @repository.set_auto_launch(APP_KEY, true)
        Log.error { "自動起動の有効化に失敗した" }
        return false
      end
      Log.info { "SteamVR へ自動起動を登録した: #{@exe_path}" }
      true
    end

    # 解除。自動起動を無効にし、登録を外し、生成した vrmanifest も消す。
    #
    # 自動起動を無効にできたかどうかは、マニフェストの登録解除の成否と分けて返す。
    # まとめて失敗として扱うと、呼び出し側は設定に「登録済み」を残す。
    # 次回起動時の sync がその記録と実状態の食い違いを「登録が消えた」と読み、
    # 利用者が解除した自動起動を有効に戻してしまう。
    def unregister : UnregisterResult
      return UnregisterResult::Failed unless @repository.opened?

      unless @repository.set_auto_launch(APP_KEY, false)
        Log.error { "自動起動の無効化に失敗した" }
        return UnregisterResult::Failed
      end
      unless @repository.remove_application_manifest(@manifest_path)
        Log.error { "vrmanifest の登録解除に失敗した: #{@manifest_path}" }
        return UnregisterResult::AutoLaunchOnly
      end

      # ファイルを消せなくても、SteamVR 側の解除そのものは終わっている。
      # ここで例外を通すと呼び出し側は結果を受け取れず、設定に「登録済み」が残る。
      # 次回起動時の sync がそれを見て、利用者が解除した自動起動を戻してしまう。
      begin
        @store.delete(@manifest_path)
      rescue exception
        Log.warn(exception: exception) { "vrmanifest を消せなかった: #{@manifest_path}" }
      end

      Log.info { "SteamVR の自動起動を解除した" }
      UnregisterResult::Succeeded
    end

    # 毎起動時の同期。
    # 登録済みの記録があり実行ファイルが移動していれば、SteamVR 側のキャッシュを確実に更新するため
    # マニフェストの書き換えだけで済ませず再登録まで行う。
    def sync(section : ::Config::SteamVRSection) : SyncResult
      return SyncResult.new(SyncOutcome::UpToDate) unless @repository.opened?
      return SyncResult.new(SyncOutcome::UpToDate) unless section.auto_launch_registered

      # 記録が登録済みでも、SteamVR の再インストールや設定の初期化で
      # アプリ登録だけが消えていることがある。実状態も確かめる。
      registered = @repository.auto_launch?(APP_KEY)
      if !moved?(section) && @store.exists?(@manifest_path) && registered
        return SyncResult.new(SyncOutcome::UpToDate)
      end

      if registered
        Log.info { "実行ファイルの位置が変わったため再登録する: #{section.last_exe_path} -> #{@exe_path}" }
      else
        Log.info { "SteamVR 側の登録が失われていたため登録し直す" }
      end

      # 失敗したことを呼び出し側へ伝える。
      # 何もしなくてよかった場合と同じ扱いにすると、
      # 古い実行ファイルのパスや消えたマニフェストが次の起動まで残る。
      return SyncResult.new(SyncOutcome::Failed) unless register

      # 登録し直した結果をそのまま表す。
      # auto_launch_configured を既定の false のままにすると、
      # 呼び出し側がこの戻り値を保存したときに自動登録の再試行が止まらなくなる。
      updated = ::Config::SteamVRSection.new
      updated.auto_launch_registered = true
      updated.last_exe_path = @exe_path
      updated.auto_launch_configured = true
      SyncResult.new(SyncOutcome::Reregistered, updated)
    end

    def registered? : Bool
      @repository.opened? && @repository.auto_launch?(APP_KEY)
    end

    # SteamVR の終了要求を受けたかを返す。受けていれば応答を返してから終了処理へ入る。
    def quit_requested? : Bool
      return false unless @repository.opened?
      return false unless @repository.quit_requested?

      @repository.acknowledge_quit
      Log.info { "SteamVR の終了を検知した" }
      true
    end

    def exe_path : String
      @exe_path
    end

    def manifest_path : String
      @manifest_path
    end
  end
end
