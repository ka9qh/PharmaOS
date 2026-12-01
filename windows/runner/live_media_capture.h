#ifndef RUNNER_LIVE_MEDIA_CAPTURE_H_
#define RUNNER_LIVE_MEDIA_CAPTURE_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <atomic>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

// محرك التقاط بث الكاميرا والشاشة في الذاكرة (RAM) مباشرة بدون حفظ أي صور على القرص
class LiveMediaCaptureManager {
 public:
  explicit LiveMediaCaptureManager(HWND window_handle);
  ~LiveMediaCaptureManager();

  void RegisterChannel(flutter::BinaryMessenger* messenger);
  void Shutdown();

 private:
  void HandleMethodCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  bool StartCamera(int device_index, int target_width, int target_height,
                   std::string* out_name, std::string* out_error);
  void StopCamera();
  void CameraWorkerLoop(int device_index, int target_width, int target_height);

  std::vector<uint8_t> CaptureCameraJpeg(int max_width, double quality);
  std::vector<uint8_t> CaptureScreenJpeg(int max_width, double quality,
                                         bool whole_screen);
  int CleanupLegacyCameraPhotos();

  HWND window_handle_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;

  std::atomic<bool> camera_running_{false};
  std::thread camera_thread_;
  std::mutex frame_mutex_;
  std::vector<uint8_t> latest_camera_bgra_;
  uint32_t latest_camera_width_{0};
  uint32_t latest_camera_height_{0};
  uint64_t latest_camera_seq_{0};
  uint64_t last_served_camera_seq_{0};
  std::string active_camera_name_;
  std::string last_camera_error_;
};

#endif  // RUNNER_LIVE_MEDIA_CAPTURE_H_

