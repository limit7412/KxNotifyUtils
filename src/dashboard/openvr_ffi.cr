module Dashboard
  # libopenvr_api.so のうち、ダッシュボードのタブを出すのに要る分だけのバインディング。
  #
  # libopenvr_api.so は同梱せず、SteamVR がインストールしたものを実行時に探して dlopen する。
  # 関数は dlsym で解決するため、ここには定数と構造体だけを置く。
  #
  # FnTable の構造体は openvr_capi.h から機械的に写したもので、KxFrameControllerManager の
  # src/steamvr/ffi.cr から移した。呼ぶ関数だけを型付きの Proc へ変換して使うため、
  # 要素はすべて関数ポインタとして宣言する。
  # 並び順そのものが ABI であり、要素を 1 つでも増減させると呼び出し先がずれる。
  #
  # Windows 版の src/steamvr/ffi.cr とは別に持つ。あちらは openvr_api.dll を LoadLibrary で読み、
  # 使うインターフェースも IVRApplications が中心で、共有できる部分が少ない。
  #
  # IVROverlay の FnTable と定数は OS に依らない。PC 版（shared_openvr_overlay.cr）もここの宣言を使う。
  # VREvent と IVRSystem の FnTable を使うのは Frame 版（openvr_overlay.cr）だけである。
  lib LibOpenVROverlay
    # EVRApplicationType_VRApplication_Background
    #
    # SteamVR が動いていなければ、起動せずに初期化のほうを失敗させる唯一の種別である。
    # Overlay（2）や Scene（1）では、動いていなければ SteamVR が起動される。
    APPLICATION_TYPE_BACKGROUND = 3
    # EVRInitError_VRInitError_None と EVROverlayError_VROverlayError_None
    ERROR_NONE = 0
    # EVRInitError_VRInitError_Init_NoServerForBackgroundApp
    #
    # Background で初期化したときに、SteamVR が動いていないことを表す。
    # 初期化の失敗のうち、これだけは異常ではない。
    ERROR_NO_SERVER_FOR_BACKGROUND_APP = 121

    # EVREventType_VREvent_Quit。SteamVR が終了しようとしている。
    EVENT_QUIT = 700
    # EVREventType_VREvent_MouseMove。レーザーの当たる位置が動いた。トリガーを引いたまま動かしている間も届く。
    EVENT_MOUSE_MOVE = 300
    # EVREventType_VREvent_MouseButtonDown。レーザーを当ててトリガーを引いた。
    EVENT_MOUSE_BUTTON_DOWN = 301
    # EVREventType_VREvent_MouseLeave。レーザーがオーバーレイの外へ出た。
    EVENT_MOUSE_LEAVE = 304
    # EVREventType_VREvent_MouseButtonUp。レーザーで押して離したときに、オーバーレイごとのイベントとして届く。
    EVENT_MOUSE_BUTTON_UP = 302
    # EVREventType_VREvent_ScrollDiscrete。スティックやタッチパッドで、ホイールの 1 刻みにあたる操作をした。
    # 届くのは、VROverlayFlags_SendVRDiscreteScrollEvents を立てたオーバーレイだけである。
    EVENT_SCROLL_DISCRETE = 305
    # VROverlayFlags_SendVRDiscreteScrollEvents。
    OVERLAY_FLAG_SEND_VR_DISCRETE_SCROLL_EVENTS = 1 << 6
    # EVREventType_VREvent_KeyboardClosed。キーボードが閉じた。完了を押さずに閉じたときもこれが届く。
    EVENT_KEYBOARD_CLOSED = 1200
    # EVREventType_VREvent_KeyboardDone。キーボードの完了が押された。打った文字は GetKeyboardText で読む。
    EVENT_KEYBOARD_DONE = 1202
    # EVREventType_VREvent_OverlayClosed。ダッシュボードのアイコンに出る「閉じる」が押された。
    EVENT_OVERLAY_CLOSED = 534
    # VROverlayFlags_EnableControlBarClose。
    # ダッシュボードの下に並ぶアイコンへポインタを合わせたとき、「閉じる」のボタンを出す。
    OVERLAY_FLAG_ENABLE_CONTROL_BAR_CLOSE = 1 << 25
    # EGamepadTextInputMode_k_EGamepadTextInputModeNormal
    TEXT_INPUT_MODE_NORMAL = 0
    # EGamepadTextInputLineMode。1 行と複数行。
    TEXT_INPUT_SINGLE_LINE    = 0
    TEXT_INPUT_MULTIPLE_LINES = 1
    # VROverlayInputMethod_Mouse。レーザーの当たった位置をマウスのイベントとして受け取る。
    OVERLAY_INPUT_METHOD_MOUSE = 1
    # EVROverlayError_VROverlayError_KeyInUse。前の接続のオーバーレイが残っているときに返る。
    OVERLAY_ERROR_KEY_IN_USE = 17
    # k_ulOverlayHandleInvalid
    OVERLAY_HANDLE_INVALID = 0_u64

    # ETextureType_TextureType_DirectX。handle は ID3D11Texture2D* である。
    TEXTURE_TYPE_DIRECTX = 0
    # EColorSpace_ColorSpace_Gamma。8 ビットの画素を sRGB の値として読ませる。SetOverlayRaw と同じ扱いになる。
    COLOR_SPACE_GAMMA = 1

    # Texture_t
    struct Texture
      handle : Void*
      type : Int32
      color_space : Int32
    end

    # HmdVector2_t
    struct HmdVector2
      v : Float32[2]
    end

    # VREvent_t。
    #
    # openvr_capi.h は Windows 以外で 4 バイト境界に詰める（#pragma pack( push, 4 )）。
    # data は最大の要素が VREvent_Reserved_t（uint64 が 6 つ）の共用体で 48 バイトになり、
    # 全体は 12 + 48 = 60 バイトである。
    # data の中身はまだ使わないため、大きさだけを合わせたバイト列として宣言する。
    # 1 バイト境界のバイト列にしてあるので、Crystal 側でも詰め物は入らない。
    struct VREvent
      event_type : UInt32
      tracked_device_index : UInt32
      event_age_seconds : Float32
      data : UInt8[48]
    end

    # VR_IVRSystem_FnTable（要素数 51）
    struct IVRSystemFnTable
      get_recommended_render_target_size : Void*                      # GetRecommendedRenderTargetSize
      get_projection_matrix : Void*                                   # GetProjectionMatrix
      get_projection_raw : Void*                                      # GetProjectionRaw
      compute_distortion : Void*                                      # ComputeDistortion
      compute_distortion_set : Void*                                  # ComputeDistortionSet
      get_eye_to_head_transform : Void*                               # GetEyeToHeadTransform
      get_time_since_last_vsync : Void*                               # GetTimeSinceLastVsync
      get_d3_d9_adapter_index : Void*                                 # GetD3D9AdapterIndex
      get_d_x_g_i_output_info : Void*                                 # GetDXGIOutputInfo
      get_output_device : Void*                                       # GetOutputDevice
      is_display_on_desktop : Void*                                   # IsDisplayOnDesktop
      set_display_visibility : Void*                                  # SetDisplayVisibility
      get_device_to_absolute_tracking_pose : Void*                    # GetDeviceToAbsoluteTrackingPose
      get_seated_zero_pose_to_standing_absolute_tracking_pose : Void* # GetSeatedZeroPoseToStandingAbsoluteTrackingPose
      get_raw_zero_pose_to_standing_absolute_tracking_pose : Void*    # GetRawZeroPoseToStandingAbsoluteTrackingPose
      get_sorted_tracked_device_indices_of_class : Void*              # GetSortedTrackedDeviceIndicesOfClass
      get_tracked_device_activity_level : Void*                       # GetTrackedDeviceActivityLevel
      apply_transform : Void*                                         # ApplyTransform
      get_tracked_device_index_for_controller_role : Void*            # GetTrackedDeviceIndexForControllerRole
      get_controller_role_for_tracked_device_index : Void*            # GetControllerRoleForTrackedDeviceIndex
      get_tracked_device_class : Void*                                # GetTrackedDeviceClass
      is_tracked_device_connected : Void*                             # IsTrackedDeviceConnected
      get_bool_tracked_device_property : Void*                        # GetBoolTrackedDeviceProperty
      get_float_tracked_device_property : Void*                       # GetFloatTrackedDeviceProperty
      get_int32_tracked_device_property : Void*                       # GetInt32TrackedDeviceProperty
      get_uint64_tracked_device_property : Void*                      # GetUint64TrackedDeviceProperty
      get_matrix34_tracked_device_property : Void*                    # GetMatrix34TrackedDeviceProperty
      get_array_tracked_device_property : Void*                       # GetArrayTrackedDeviceProperty
      get_string_tracked_device_property : Void*                      # GetStringTrackedDeviceProperty
      get_prop_error_name_from_enum : Void*                           # GetPropErrorNameFromEnum
      poll_next_event : Void*                                         # PollNextEvent
      poll_next_event_with_pose : Void*                               # PollNextEventWithPose
      poll_next_event_with_pose_and_overlays : Void*                  # PollNextEventWithPoseAndOverlays
      get_event_type_name_from_enum : Void*                           # GetEventTypeNameFromEnum
      get_hidden_area_mesh : Void*                                    # GetHiddenAreaMesh
      get_eye_tracked_foveation_center : Void*                        # GetEyeTrackedFoveationCenter
      get_eye_tracked_foveation_center_for_projection : Void*         # GetEyeTrackedFoveationCenterForProjection
      get_controller_state : Void*                                    # GetControllerState
      get_controller_state_with_pose : Void*                          # GetControllerStateWithPose
      trigger_haptic_pulse : Void*                                    # TriggerHapticPulse
      get_button_id_name_from_enum : Void*                            # GetButtonIdNameFromEnum
      get_controller_axis_type_name_from_enum : Void*                 # GetControllerAxisTypeNameFromEnum
      is_input_available : Void*                                      # IsInputAvailable
      is_steam_v_r_drawing_controllers : Void*                        # IsSteamVRDrawingControllers
      should_application_pause : Void*                                # ShouldApplicationPause
      should_application_reduce_rendering_work : Void*                # ShouldApplicationReduceRenderingWork
      perform_firmware_update : Void*                                 # PerformFirmwareUpdate
      acknowledge_quit_exiting : Void*                                # AcknowledgeQuit_Exiting
      get_app_container_file_paths : Void*                            # GetAppContainerFilePaths
      get_runtime_version : Void*                                     # GetRuntimeVersion
      set_s_d_k_version : Void*                                       # SetSDKVersion
    end

    # VR_IVROverlay_FnTable（要素数 82）。ダッシュボードのタブを出すのに使う。
    struct IVROverlayFnTable
      find_overlay : Void*                                   # FindOverlay
      create_overlay : Void*                                 # CreateOverlay
      create_subview_overlay : Void*                         # CreateSubviewOverlay
      destroy_overlay : Void*                                # DestroyOverlay
      get_overlay_key : Void*                                # GetOverlayKey
      get_overlay_name : Void*                               # GetOverlayName
      set_overlay_name : Void*                               # SetOverlayName
      get_overlay_image_data : Void*                         # GetOverlayImageData
      get_overlay_error_name_from_enum : Void*               # GetOverlayErrorNameFromEnum
      set_overlay_rendering_pid : Void*                      # SetOverlayRenderingPid
      get_overlay_rendering_pid : Void*                      # GetOverlayRenderingPid
      set_overlay_flag : Void*                               # SetOverlayFlag
      get_overlay_flag : Void*                               # GetOverlayFlag
      get_overlay_flags : Void*                              # GetOverlayFlags
      set_overlay_color : Void*                              # SetOverlayColor
      get_overlay_color : Void*                              # GetOverlayColor
      set_overlay_alpha : Void*                              # SetOverlayAlpha
      get_overlay_alpha : Void*                              # GetOverlayAlpha
      set_overlay_texel_aspect : Void*                       # SetOverlayTexelAspect
      get_overlay_texel_aspect : Void*                       # GetOverlayTexelAspect
      set_overlay_sort_order : Void*                         # SetOverlaySortOrder
      get_overlay_sort_order : Void*                         # GetOverlaySortOrder
      set_overlay_width_in_meters : Void*                    # SetOverlayWidthInMeters
      get_overlay_width_in_meters : Void*                    # GetOverlayWidthInMeters
      set_overlay_curvature : Void*                          # SetOverlayCurvature
      get_overlay_curvature : Void*                          # GetOverlayCurvature
      set_overlay_pre_curve_pitch : Void*                    # SetOverlayPreCurvePitch
      get_overlay_pre_curve_pitch : Void*                    # GetOverlayPreCurvePitch
      set_overlay_texture_color_space : Void*                # SetOverlayTextureColorSpace
      get_overlay_texture_color_space : Void*                # GetOverlayTextureColorSpace
      set_overlay_texture_bounds : Void*                     # SetOverlayTextureBounds
      get_overlay_texture_bounds : Void*                     # GetOverlayTextureBounds
      get_overlay_transform_type : Void*                     # GetOverlayTransformType
      set_overlay_transform_absolute : Void*                 # SetOverlayTransformAbsolute
      get_overlay_transform_absolute : Void*                 # GetOverlayTransformAbsolute
      set_overlay_transform_tracked_device_relative : Void*  # SetOverlayTransformTrackedDeviceRelative
      get_overlay_transform_tracked_device_relative : Void*  # GetOverlayTransformTrackedDeviceRelative
      set_overlay_transform_tracked_device_component : Void* # SetOverlayTransformTrackedDeviceComponent
      get_overlay_transform_tracked_device_component : Void* # GetOverlayTransformTrackedDeviceComponent
      set_overlay_transform_cursor : Void*                   # SetOverlayTransformCursor
      get_overlay_transform_cursor : Void*                   # GetOverlayTransformCursor
      set_overlay_transform_projection : Void*               # SetOverlayTransformProjection
      set_subview_position : Void*                           # SetSubviewPosition
      show_overlay : Void*                                   # ShowOverlay
      hide_overlay : Void*                                   # HideOverlay
      is_overlay_visible : Void*                             # IsOverlayVisible
      get_transform_for_overlay_coordinates : Void*          # GetTransformForOverlayCoordinates
      wait_frame_sync : Void*                                # WaitFrameSync
      poll_next_overlay_event : Void*                        # PollNextOverlayEvent
      get_overlay_input_method : Void*                       # GetOverlayInputMethod
      set_overlay_input_method : Void*                       # SetOverlayInputMethod
      get_overlay_mouse_scale : Void*                        # GetOverlayMouseScale
      set_overlay_mouse_scale : Void*                        # SetOverlayMouseScale
      compute_overlay_intersection : Void*                   # ComputeOverlayIntersection
      is_hover_target_overlay : Void*                        # IsHoverTargetOverlay
      set_overlay_intersection_mask : Void*                  # SetOverlayIntersectionMask
      trigger_laser_mouse_haptic_vibration : Void*           # TriggerLaserMouseHapticVibration
      set_overlay_cursor : Void*                             # SetOverlayCursor
      set_overlay_cursor_position_override : Void*           # SetOverlayCursorPositionOverride
      clear_overlay_cursor_position_override : Void*         # ClearOverlayCursorPositionOverride
      set_overlay_texture : Void*                            # SetOverlayTexture
      clear_overlay_texture : Void*                          # ClearOverlayTexture
      set_overlay_raw : Void*                                # SetOverlayRaw
      set_overlay_from_file : Void*                          # SetOverlayFromFile
      get_overlay_texture : Void*                            # GetOverlayTexture
      release_native_overlay_handle : Void*                  # ReleaseNativeOverlayHandle
      get_overlay_texture_size : Void*                       # GetOverlayTextureSize
      create_dashboard_overlay : Void*                       # CreateDashboardOverlay
      is_dashboard_visible : Void*                           # IsDashboardVisible
      is_active_dashboard_overlay : Void*                    # IsActiveDashboardOverlay
      set_dashboard_overlay_scene_process : Void*            # SetDashboardOverlaySceneProcess
      get_dashboard_overlay_scene_process : Void*            # GetDashboardOverlaySceneProcess
      show_dashboard : Void*                                 # ShowDashboard
      get_primary_dashboard_device : Void*                   # GetPrimaryDashboardDevice
      show_keyboard : Void*                                  # ShowKeyboard
      show_keyboard_for_overlay : Void*                      # ShowKeyboardForOverlay
      get_keyboard_text : Void*                              # GetKeyboardText
      hide_keyboard : Void*                                  # HideKeyboard
      set_keyboard_transform_absolute : Void*                # SetKeyboardTransformAbsolute
      set_keyboard_position_for_overlay : Void*              # SetKeyboardPositionForOverlay
      show_message_overlay : Void*                           # ShowMessageOverlay
      close_message_overlay : Void*                          # CloseMessageOverlay
    end

    alias PVREvent = VREvent*
  end
end
