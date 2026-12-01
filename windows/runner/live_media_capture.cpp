#include "live_media_capture.h"

#include <flutter/standard_method_codec.h>
#include <mfapi.h>
#include <mferror.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <propvarutil.h>
#include <shlobj.h>
#include <shlwapi.h>
#include <wincodec.h>
#include <wrl/client.h>

#include <algorithm>
#include <chrono>
#include <cstring>

#ifndef PW_RENDERFULLCONTENT
#define PW_RENDERFULLCONTENT 0x00000002
#endif

using Microsoft::WRL::ComPtr;

namespace {

std::string Utf8FromWide(const std::wstring& wstr) {
  if (wstr.empty()) return {};
  int size_needed = WideCharToMultiByte(
      CP_UTF8, 0, wstr.data(), static_cast<int>(wstr.size()), nullptr, 0,
      nullptr, nullptr);
  if (size_needed <= 0) return {};
  std::string result(static_cast<size_t>(size_needed), 0);
  WideCharToMultiByte(CP_UTF8, 0, wstr.data(), static_cast<int>(wstr.size()),
                      result.data(), size_needed, nullptr, nullptr);
  return result;
}

// ضغط مصفوفة بكسلات BGR32 داخل الذاكرة إلى JPEG دون أي كتابة على القرص
std::vector<uint8_t> EncodeBgr32ToJpegInMemory(const uint8_t* pixels,
                                               uint32_t src_w, uint32_t src_h,
                                               uint32_t src_stride,
                                               int max_width, double quality) {
  if (!pixels || src_w == 0 || src_h == 0 || src_stride == 0) return {};

  ComPtr<IWICImagingFactory> factory;
  HRESULT hr = CoCreateInstance(CLSID_WICImagingFactory, nullptr,
                                CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&factory));
  if (FAILED(hr) || !factory) return {};

  ComPtr<IWICBitmap> bitmap;
  hr = factory->CreateBitmapFromMemory(
      src_w, src_h, GUID_WICPixelFormat32bppBGR, src_stride,
      src_stride * src_h, const_cast<BYTE*>(pixels), &bitmap);
  if (FAILED(hr) || !bitmap) return {};

  ComPtr<IWICBitmapSource> source = bitmap;
  uint32_t out_w = src_w;
  uint32_t out_h = src_h;

  if (max_width > 0 && src_w > static_cast<uint32_t>(max_width)) {
    out_w = static_cast<uint32_t>(max_width);
    out_h = (std::max)(
        1u, static_cast<uint32_t>((static_cast<uint64_t>(src_h) * out_w) /
                                  src_w));
    ComPtr<IWICBitmapScaler> scaler;
    if (SUCCEEDED(factory->CreateBitmapScaler(&scaler)) && scaler) {
      if (SUCCEEDED(scaler->Initialize(bitmap.Get(), out_w, out_h,
                                       WICBitmapInterpolationModeLinear))) {
        source = scaler;
      } else {
        out_w = src_w;
        out_h = src_h;
      }
    }
  }

  ComPtr<IStream> mem_stream;
  hr = CreateStreamOnHGlobal(nullptr, TRUE, &mem_stream);
  if (FAILED(hr) || !mem_stream) return {};

  ComPtr<IWICBitmapEncoder> encoder;
  hr = factory->CreateEncoder(GUID_ContainerFormatJpeg, nullptr, &encoder);
  if (FAILED(hr) || !encoder) return {};

  hr = encoder->Initialize(mem_stream.Get(), WICBitmapEncoderNoCache);
  if (FAILED(hr)) return {};

  ComPtr<IWICBitmapFrameEncode> frame_encode;
  ComPtr<IPropertyBag2> prop_bag;
  hr = encoder->CreateNewFrame(&frame_encode, &prop_bag);
  if (FAILED(hr) || !frame_encode) return {};

  if (prop_bag) {
    PROPBAG2 option = {};
    option.pstrName = const_cast<LPOLESTR>(L"ImageQuality");
    VARIANT var_val;
    VariantInit(&var_val);
    var_val.vt = VT_R4;
    float clamped_q =
        static_cast<float>((std::max)(0.15, (std::min)(0.92, quality)));
    var_val.fltVal = clamped_q;
    prop_bag->Write(1, &option, &var_val);
    VariantClear(&var_val);
  }

  hr = frame_encode->Initialize(prop_bag.Get());
  if (FAILED(hr)) return {};

  hr = frame_encode->SetSize(out_w, out_h);
  if (FAILED(hr)) return {};

  WICPixelFormatGUID pix_fmt = GUID_WICPixelFormat24bppBGR;
  frame_encode->SetPixelFormat(&pix_fmt);

  hr = frame_encode->WriteSource(source.Get(), nullptr);
  if (FAILED(hr)) return {};

  hr = frame_encode->Commit();
  if (FAILED(hr)) return {};

  hr = encoder->Commit();
  if (FAILED(hr)) return {};

  HGLOBAL hglobal = nullptr;
  hr = GetHGlobalFromStream(mem_stream.Get(), &hglobal);
  if (FAILED(hr) || !hglobal) return {};

  STATSTG stat = {};
  mem_stream->Stat(&stat, STATFLAG_NONAME);
  size_t byte_size = static_cast<size_t>(stat.cbSize.QuadPart);
  if (byte_size == 0) return {};

  void* locked = GlobalLock(hglobal);
  if (!locked) return {};

  std::vector<uint8_t> jpeg_bytes(byte_size);
  std::memcpy(jpeg_bytes.data(), locked, byte_size);
  GlobalUnlock(hglobal);
  return jpeg_bytes;
}

}  // namespace

LiveMediaCaptureManager::LiveMediaCaptureManager(HWND window_handle)
    : window_handle_(window_handle) {}

LiveMediaCaptureManager::~LiveMediaCaptureManager() { Shutdown(); }

void LiveMediaCaptureManager::RegisterChannel(
    flutter::BinaryMessenger* messenger) {
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "pharmaos/live_media",
      &flutter::StandardMethodCodec::GetInstance());

  channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        this->HandleMethodCall(call, std::move(result));
      });
}

void LiveMediaCaptureManager::Shutdown() {
  StopCamera();
  if (channel_) {
    channel_->SetMethodCallHandler(nullptr);
    channel_.reset();
  }
}

void LiveMediaCaptureManager::HandleMethodCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const auto& method = call.method_name();
  const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());

  auto get_int = [&](const char* key, int fallback) -> int {
    if (!args) return fallback;
    auto it = args->find(flutter::EncodableValue(key));
    if (it == args->end()) return fallback;
    if (auto* v = std::get_if<int>(&it->second)) return *v;
    if (auto* v64 = std::get_if<int64_t>(&it->second))
      return static_cast<int>(*v64);
    return fallback;
  };
  auto get_double = [&](const char* key, double fallback) -> double {
    if (!args) return fallback;
    auto it = args->find(flutter::EncodableValue(key));
    if (it == args->end()) return fallback;
    if (auto* v = std::get_if<double>(&it->second)) return *v;
    if (auto* vi = std::get_if<int>(&it->second))
      return static_cast<double>(*vi);
    return fallback;
  };
  auto get_bool = [&](const char* key, bool fallback) -> bool {
    if (!args) return fallback;
    auto it = args->find(flutter::EncodableValue(key));
    if (it == args->end()) return fallback;
    if (auto* v = std::get_if<bool>(&it->second)) return *v;
    return fallback;
  };

  if (method == "startCamera") {
    int device_index = get_int("deviceIndex", 0);
    int width = get_int("width", 640);
    int height = get_int("height", 360);
    std::string cam_name;
    std::string err;
    bool ok = StartCamera(device_index, width, height, &cam_name, &err);
    flutter::EncodableMap resp;
    resp[flutter::EncodableValue("started")] = flutter::EncodableValue(ok);
    resp[flutter::EncodableValue("cameraName")] =
        flutter::EncodableValue(cam_name);
    resp[flutter::EncodableValue("error")] = flutter::EncodableValue(err);
    result->Success(flutter::EncodableValue(resp));
    return;
  }

  if (method == "stopCamera") {
    StopCamera();
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "captureCameraFrame") {
    int max_width = get_int("maxWidth", 480);
    double quality = get_double("quality", 0.45);
    auto bytes = CaptureCameraJpeg(max_width, quality);
    if (bytes.empty()) {
      result->Success(flutter::EncodableValue());
    } else {
      result->Success(flutter::EncodableValue(bytes));
    }
    return;
  }

  if (method == "captureScreenFrame") {
    int max_width = get_int("maxWidth", 640);
    double quality = get_double("quality", 0.5);
    bool whole_screen = get_bool("wholeScreen", false);
    auto bytes = CaptureScreenJpeg(max_width, quality, whole_screen);
    if (bytes.empty()) {
      result->Success(flutter::EncodableValue());
    } else {
      result->Success(flutter::EncodableValue(bytes));
    }
    return;
  }

  if (method == "cleanupLegacyPhotos") {
    int deleted = CleanupLegacyCameraPhotos();
    result->Success(flutter::EncodableValue(deleted));
    return;
  }

  result->NotImplemented();
}

bool LiveMediaCaptureManager::StartCamera(int device_index, int target_width,
                                          int target_height,
                                          std::string* out_name,
                                          std::string* out_error) {
  if (camera_running_.load()) {
    if (out_name) *out_name = active_camera_name_;
    return true;
  }

  StopCamera();

  {
    std::lock_guard<std::mutex> lock(frame_mutex_);
    latest_camera_bgra_.clear();
    latest_camera_width_ = 0;
    latest_camera_height_ = 0;
    latest_camera_seq_ = 0;
    last_served_camera_seq_ = 0;
    last_camera_error_.clear();
  }

  camera_running_.store(true);
  camera_thread_ = std::thread([this, device_index, target_width, target_height]() {
    this->CameraWorkerLoop(device_index, target_width, target_height);
  });

  // انتظار قصير غير حظري لتهيئة الكاميرا وإعطاء الاسم
  for (int i = 0; i < 15; ++i) {
    if (!camera_running_.load()) break;
    {
      std::lock_guard<std::mutex> lock(frame_mutex_);
      if (!active_camera_name_.empty() || !last_camera_error_.empty()) break;
    }
    std::this_thread::sleep_for(std::chrono::milliseconds(40));
  }

  std::lock_guard<std::mutex> lock(frame_mutex_);
  if (out_name) *out_name = active_camera_name_;
  if (out_error) *out_error = last_camera_error_;
  return camera_running_.load() && last_camera_error_.empty();
}

void LiveMediaCaptureManager::StopCamera() {
  camera_running_.store(false);
  if (camera_thread_.joinable()) {
    camera_thread_.join();
  }
  std::lock_guard<std::mutex> lock(frame_mutex_);
  latest_camera_bgra_.clear();
  latest_camera_width_ = 0;
  latest_camera_height_ = 0;
}

void LiveMediaCaptureManager::CameraWorkerLoop(int device_index,
                                               int target_width,
                                               int target_height) {
  HRESULT co_hr = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  bool mf_started = SUCCEEDED(MFStartup(MF_VERSION));

  auto cleanup_com = [&]() {
    if (mf_started) MFShutdown();
    if (SUCCEEDED(co_hr)) CoUninitialize();
  };

  if (!mf_started) {
    {
      std::lock_guard<std::mutex> lock(frame_mutex_);
      last_camera_error_ = "MFStartup failed";
    }
    camera_running_.store(false);
    cleanup_com();
    return;
  }

  ComPtr<IMFAttributes> enum_attrs;
  IMFActivate** raw_devices = nullptr;
  UINT32 device_count = 0;
  HRESULT hr = MFCreateAttributes(&enum_attrs, 1);
  if (SUCCEEDED(hr)) {
    hr = enum_attrs->SetGUID(MF_DEVSOURCE_ATTRIBUTE_SOURCE_TYPE,
                             MF_DEVSOURCE_ATTRIBUTE_SOURCE_TYPE_VIDCAP_GUID);
  }
  if (SUCCEEDED(hr)) {
    hr = MFEnumDeviceSources(enum_attrs.Get(), &raw_devices, &device_count);
  }

  auto release_devices = [&]() {
    if (raw_devices) {
      for (UINT32 i = 0; i < device_count; ++i) {
        if (raw_devices[i]) raw_devices[i]->Release();
      }
      CoTaskMemFree(raw_devices);
      raw_devices = nullptr;
    }
  };

  if (FAILED(hr) || device_count == 0) {
    release_devices();
    {
      std::lock_guard<std::mutex> lock(frame_mutex_);
      last_camera_error_ = "No camera device available";
    }
    camera_running_.store(false);
    cleanup_com();
    return;
  }

  UINT32 chosen = (device_index >= 0 &&
                   static_cast<UINT32>(device_index) < device_count)
                      ? static_cast<UINT32>(device_index)
                      : 0;

  wchar_t* friendly_name = nullptr;
  UINT32 name_len = 0;
  if (SUCCEEDED(raw_devices[chosen]->GetAllocatedString(
          MF_DEVSOURCE_ATTRIBUTE_FRIENDLY_NAME, &friendly_name, &name_len)) &&
      friendly_name) {
    std::lock_guard<std::mutex> lock(frame_mutex_);
    active_camera_name_ = Utf8FromWide(std::wstring(friendly_name, name_len));
    CoTaskMemFree(friendly_name);
  }

  ComPtr<IMFMediaSource> media_source;
  hr = raw_devices[chosen]->ActivateObject(IID_PPV_ARGS(&media_source));
  release_devices();

  if (FAILED(hr) || !media_source) {
    {
      std::lock_guard<std::mutex> lock(frame_mutex_);
      last_camera_error_ = "Failed to activate camera media source";
    }
    camera_running_.store(false);
    cleanup_com();
    return;
  }

  ComPtr<IMFAttributes> reader_attrs;
  MFCreateAttributes(&reader_attrs, 1);
  if (reader_attrs) {
    reader_attrs->SetUINT32(MF_SOURCE_READER_ENABLE_VIDEO_PROCESSING, TRUE);
  }

  ComPtr<IMFSourceReader> reader;
  hr = MFCreateSourceReaderFromMediaSource(media_source.Get(),
                                           reader_attrs.Get(), &reader);
  if (FAILED(hr) || !reader) {
    media_source->Shutdown();
    {
      std::lock_guard<std::mutex> lock(frame_mutex_);
      last_camera_error_ = "Failed to create MFSourceReader";
    }
    camera_running_.store(false);
    cleanup_com();
    return;
  }

  // ضبط صيغة الإخراج إلى RGB32 مع طلب دقة متوازنة إذا كانت مدعومة
  ComPtr<IMFMediaType> rgb_type;
  MFCreateMediaType(&rgb_type);
  if (rgb_type) {
    rgb_type->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video);
    rgb_type->SetGUID(MF_MT_SUBTYPE, MFVideoFormat_RGB32);
    reader->SetCurrentMediaType(
        static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM), nullptr,
        rgb_type.Get());
  }

  // قراءة الأبعاد الفعلية المختارة من المصدر
  UINT32 frame_w = static_cast<UINT32>(target_width > 0 ? target_width : 640);
  UINT32 frame_h = static_cast<UINT32>(target_height > 0 ? target_height : 480);
  LONG default_stride = static_cast<LONG>(frame_w * 4);

  ComPtr<IMFMediaType> active_type;
  if (SUCCEEDED(reader->GetCurrentMediaType(
          static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM),
          &active_type)) &&
      active_type) {
    UINT32 w = 0, h = 0;
    if (SUCCEEDED(MFGetAttributeSize(active_type.Get(), MF_MT_FRAME_SIZE, &w,
                                     &h)) &&
        w > 0 && h > 0) {
      frame_w = w;
      frame_h = h;
    }
    UINT32 tmp_stride = 0;
    if (SUCCEEDED(active_type->GetUINT32(MF_MT_DEFAULT_STRIDE, &tmp_stride))) {
      default_stride = static_cast<LONG>(tmp_stride);
    } else {
      LONG computed = 0;
      if (SUCCEEDED(MFGetStrideForBitmapInfoHeader(
              MFVideoFormat_RGB32.Data1, frame_w, &computed)) &&
          computed != 0) {
        default_stride = computed;
      } else {
        default_stride = static_cast<LONG>(frame_w * 4);
      }
    }
  }

  while (camera_running_.load()) {
    DWORD stream_idx = 0;
    DWORD flags = 0;
    LONGLONG ts = 0;
    ComPtr<IMFSample> sample;

    hr = reader->ReadSample(
        static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM), 0,
        &stream_idx, &flags, &ts, &sample);
    if (FAILED(hr)) {
      std::this_thread::sleep_for(std::chrono::milliseconds(40));
      continue;
    }
    if ((flags & MF_SOURCE_READERF_CURRENTMEDIATYPECHANGED) != 0) {
      ComPtr<IMFMediaType> new_type;
      if (SUCCEEDED(reader->GetCurrentMediaType(
              static_cast<DWORD>(MF_SOURCE_READER_FIRST_VIDEO_STREAM),
              &new_type)) &&
          new_type) {
        UINT32 w = 0, h = 0;
        if (SUCCEEDED(
                MFGetAttributeSize(new_type.Get(), MF_MT_FRAME_SIZE, &w, &h)) &&
            w > 0 && h > 0) {
          frame_w = w;
          frame_h = h;
          default_stride = static_cast<LONG>(frame_w * 4);
        }
      }
    }
    if (!sample) {
      std::this_thread::sleep_for(std::chrono::milliseconds(15));
      continue;
    }

    ComPtr<IMFMediaBuffer> buffer;
    if (FAILED(sample->ConvertToContiguousBuffer(&buffer)) || !buffer) {
      continue;
    }

    BYTE* raw_ptr = nullptr;
    DWORD max_len = 0;
    DWORD cur_len = 0;
    if (SUCCEEDED(buffer->Lock(&raw_ptr, &max_len, &cur_len)) && raw_ptr &&
        cur_len >= frame_w * frame_h * 4) {
      uint32_t row_bytes = frame_w * 4;
      size_t total_bytes = static_cast<size_t>(row_bytes) * frame_h;
      std::vector<uint8_t> frame_copy(total_bytes);

      LONG abs_stride = std::abs(default_stride);
      if (abs_stride < static_cast<LONG>(row_bytes)) {
        abs_stride = static_cast<LONG>(row_bytes);
      }

      if (default_stride < 0) {
        // قلب رأسي للـ bottom-up DIB ليصبح top-down
        for (uint32_t y = 0; y < frame_h; ++y) {
          uint32_t src_row = (frame_h - 1) - y;
          std::memcpy(frame_copy.data() + static_cast<size_t>(y) * row_bytes,
                      raw_ptr + static_cast<size_t>(src_row) * abs_stride,
                      row_bytes);
        }
      } else {
        for (uint32_t y = 0; y < frame_h; ++y) {
          std::memcpy(frame_copy.data() + static_cast<size_t>(y) * row_bytes,
                      raw_ptr + static_cast<size_t>(y) * abs_stride,
                      row_bytes);
        }
      }

      buffer->Unlock();

      std::lock_guard<std::mutex> lock(frame_mutex_);
      latest_camera_bgra_ = std::move(frame_copy);
      latest_camera_width_ = frame_w;
      latest_camera_height_ = frame_h;
      latest_camera_seq_++;
    } else {
      buffer->Unlock();
    }

    // ~20 FPS حد أقصى لالتقاط الخلفية دون إرهاق المعالج
    std::this_thread::sleep_for(std::chrono::milliseconds(45));
  }

  media_source->Shutdown();
  cleanup_com();
}

std::vector<uint8_t> LiveMediaCaptureManager::CaptureCameraJpeg(int max_width,
                                                                double quality) {
  std::vector<uint8_t> bgra;
  uint32_t w = 0, h = 0;
  {
    std::lock_guard<std::mutex> lock(frame_mutex_);
    if (latest_camera_bgra_.empty() || latest_camera_width_ == 0 ||
        latest_camera_height_ == 0) {
      return {};
    }
    if (latest_camera_seq_ == last_served_camera_seq_ && latest_camera_seq_ > 1) {
      // يمكن إعادة الإطار الأخير لو لم يلتقط جديد بعد، أو ترك Dart يقرر الإرسال
    }
    last_served_camera_seq_ = latest_camera_seq_;
    bgra = latest_camera_bgra_;
    w = latest_camera_width_;
    h = latest_camera_height_;
  }
  return EncodeBgr32ToJpegInMemory(bgra.data(), w, h, w * 4, max_width,
                                   quality);
}

std::vector<uint8_t> LiveMediaCaptureManager::CaptureScreenJpeg(
    int max_width, double quality, bool whole_screen) {
  int w = 0;
  int h = 0;
  HDC source_dc = nullptr;
  bool release_screen_dc = false;
  bool use_print_window = false;

  if (!whole_screen && window_handle_ && IsWindow(window_handle_) &&
      !IsIconic(window_handle_)) {
    RECT rc = {};
    if (GetWindowRect(window_handle_, &rc)) {
      w = rc.right - rc.left;
      h = rc.bottom - rc.top;
      use_print_window = (w > 0 && h > 0);
    }
  }

  if (!use_print_window) {
    w = GetSystemMetrics(SM_CXSCREEN);
    h = GetSystemMetrics(SM_CYSCREEN);
    source_dc = GetDC(nullptr);
    release_screen_dc = true;
  } else {
    source_dc = GetDC(nullptr);
    release_screen_dc = true;
  }

  if (!source_dc || w <= 0 || h <= 0) {
    if (source_dc && release_screen_dc) ReleaseDC(nullptr, source_dc);
    return {};
  }

  HDC mem_dc = CreateCompatibleDC(source_dc);
  if (!mem_dc) {
    if (release_screen_dc) ReleaseDC(nullptr, source_dc);
    return {};
  }

  BITMAPINFO bmi = {};
  bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  bmi.bmiHeader.biWidth = w;
  bmi.bmiHeader.biHeight = -h;  // Top-down BGR32
  bmi.bmiHeader.biPlanes = 1;
  bmi.bmiHeader.biBitCount = 32;
  bmi.bmiHeader.biCompression = BI_RGB;

  void* dib_bits = nullptr;
  HBITMAP hbitmap =
      CreateDIBSection(source_dc, &bmi, DIB_RGB_COLORS, &dib_bits, nullptr, 0);
  if (!hbitmap || !dib_bits) {
    DeleteDC(mem_dc);
    if (release_screen_dc) ReleaseDC(nullptr, source_dc);
    return {};
  }

  HGDIOBJ old_obj = SelectObject(mem_dc, hbitmap);
  bool captured = false;

  if (use_print_window) {
    captured = (PrintWindow(window_handle_, mem_dc, PW_RENDERFULLCONTENT) != 0);
    if (!captured) {
      RECT rc = {};
      GetWindowRect(window_handle_, &rc);
      captured = (BitBlt(mem_dc, 0, 0, w, h, source_dc, rc.left, rc.top,
                         SRCCOPY) != 0);
    }
  } else {
    captured = (BitBlt(mem_dc, 0, 0, w, h, source_dc, 0, 0, SRCCOPY) != 0);
  }

  std::vector<uint8_t> jpeg;
  if (captured) {
    jpeg = EncodeBgr32ToJpegInMemory(static_cast<const uint8_t*>(dib_bits),
                                     static_cast<uint32_t>(w),
                                     static_cast<uint32_t>(h),
                                     static_cast<uint32_t>(w) * 4, max_width,
                                     quality);
  }

  SelectObject(mem_dc, old_obj);
  DeleteObject(hbitmap);
  DeleteDC(mem_dc);
  if (release_screen_dc) ReleaseDC(nullptr, source_dc);
  return jpeg;
}

int LiveMediaCaptureManager::CleanupLegacyCameraPhotos() {
  PWSTR pictures_path = nullptr;
  if (FAILED(SHGetKnownFolderPath(FOLDERID_Pictures, 0, nullptr,
                                  &pictures_path)) ||
      !pictures_path) {
    return 0;
  }

  std::wstring pattern = std::wstring(pictures_path) + L"\\PhotoCapture_*.jpeg";
  std::wstring dir = std::wstring(pictures_path) + L"\\";
  CoTaskMemFree(pictures_path);

  WIN32_FIND_DATAW fd = {};
  HANDLE hFind = FindFirstFileW(pattern.c_str(), &fd);
  if (hFind == INVALID_HANDLE_VALUE) return 0;

  int deleted = 0;
  do {
    if ((fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) == 0) {
      std::wstring full = dir + fd.cFileName;
      if (DeleteFileW(full.c_str())) {
        deleted++;
      }
    }
  } while (FindNextFileW(hFind, &fd));

  FindClose(hFind);
  return deleted;
}

