#include "windows_smtc.h"

#include <roapi.h>
#include <systemmediatransportcontrolsinterop.h>
#include <windows.foundation.h>
#include <windows.media.h>
#include <windows.storage.streams.h>
#include <winstring.h>
#include <wrl/client.h>
#include <wrl/event.h>
#include <wrl/implements.h>

#include <algorithm>
#include <atomic>
#include <memory>

#pragma comment(lib, "runtimeobject.lib")

namespace {

using Microsoft::WRL::Callback;
using Microsoft::WRL::ClassicCom;
using Microsoft::WRL::ComPtr;
using Microsoft::WRL::FtmBase;
using Microsoft::WRL::Implements;
using Microsoft::WRL::RuntimeClassFlags;

using ABI::Windows::Foundation::AsyncStatus;
using ABI::Windows::Foundation::IAsyncInfo;
using ABI::Windows::Foundation::IAsyncOperation;
using ABI::Windows::Foundation::IAsyncOperationCompletedHandler;
using ABI::Windows::Foundation::ITypedEventHandler;
using ABI::Windows::Foundation::TimeSpan;
using ABI::Windows::Media::IMusicDisplayProperties;
using ABI::Windows::Media::IMusicDisplayProperties2;
using ABI::Windows::Media::IPlaybackPositionChangeRequestedEventArgs;
using ABI::Windows::Media::ISystemMediaTransportControls;
using ABI::Windows::Media::ISystemMediaTransportControls2;
using ABI::Windows::Media::
    ISystemMediaTransportControlsButtonPressedEventArgs;
using ABI::Windows::Media::ISystemMediaTransportControlsDisplayUpdater;
using ABI::Windows::Media::ISystemMediaTransportControlsTimelineProperties;
using ABI::Windows::Media::MediaPlaybackStatus;
using ABI::Windows::Media::MediaPlaybackStatus_Changing;
using ABI::Windows::Media::MediaPlaybackStatus_Closed;
using ABI::Windows::Media::MediaPlaybackStatus_Paused;
using ABI::Windows::Media::MediaPlaybackStatus_Playing;
using ABI::Windows::Media::MediaPlaybackStatus_Stopped;
using ABI::Windows::Media::MediaPlaybackType_Music;
using ABI::Windows::Media::PlaybackPositionChangeRequestedEventArgs;
using ABI::Windows::Media::SystemMediaTransportControls;
using ABI::Windows::Media::SystemMediaTransportControlsButton;
using ABI::Windows::Media::SystemMediaTransportControlsButton_Next;
using ABI::Windows::Media::SystemMediaTransportControlsButton_Pause;
using ABI::Windows::Media::SystemMediaTransportControlsButton_Play;
using ABI::Windows::Media::SystemMediaTransportControlsButton_Previous;
using ABI::Windows::Media::SystemMediaTransportControlsButton_Stop;
using ABI::Windows::Media::SystemMediaTransportControlsButtonPressedEventArgs;
using ABI::Windows::Storage::Streams::IDataWriter;
using ABI::Windows::Storage::Streams::IDataWriterFactory;
using ABI::Windows::Storage::Streams::IOutputStream;
using ABI::Windows::Storage::Streams::IRandomAccessStream;
using ABI::Windows::Storage::Streams::IRandomAccessStreamReference;
using ABI::Windows::Storage::Streams::IRandomAccessStreamReferenceStatics;

using ButtonPressedHandler =
    ITypedEventHandler<SystemMediaTransportControls*,
                       SystemMediaTransportControlsButtonPressedEventArgs*>;
using PositionChangeHandler =
    ITypedEventHandler<SystemMediaTransportControls*,
                       PlaybackPositionChangeRequestedEventArgs*>;
using StoreCompletedHandler = IAsyncOperationCompletedHandler<UINT32>;

constexpr int64_t kTicksPerMillisecond = 10000;

// Exception-free HSTRING reference wrapper compatible with _HAS_EXCEPTIONS=0.
class StackHString {
 public:
  explicit StackHString(const std::wstring& str) {
    if (!str.empty()) {
      const HRESULT hr = ::WindowsCreateStringReference(
          str.c_str(), static_cast<UINT32>(str.size()), &header_, &value_);
      if (FAILED(hr)) {
        value_ = nullptr;
      }
    }
  }

  template <size_t N>
  explicit StackHString(const wchar_t (&literal)[N]) {
    if constexpr (N > 1) {
      const HRESULT hr = ::WindowsCreateStringReference(
          literal, static_cast<UINT32>(N - 1), &header_, &value_);
      if (FAILED(hr)) {
        value_ = nullptr;
      }
    }
  }

  StackHString(const StackHString&) = delete;
  StackHString& operator=(const StackHString&) = delete;

  HSTRING get() const { return value_; }

 private:
  HSTRING_HEADER header_ = {};
  HSTRING value_ = nullptr;
};

template <typename T>
HRESULT GetActivationFactoryForClass(const wchar_t* class_name,
                                     ComPtr<T>& factory) {
  HSTRING_HEADER header = {};
  HSTRING hstr = nullptr;
  const UINT32 len = static_cast<UINT32>(wcslen(class_name));
  HRESULT hr = ::WindowsCreateStringReference(class_name, len, &header, &hstr);
  if (FAILED(hr)) return hr;
  return ::RoGetActivationFactory(
      hstr, IID_PPV_ARGS(factory.ReleaseAndGetAddressOf()));
}

template <typename T>
HRESULT ActivateInstanceForClass(const wchar_t* class_name,
                                 ComPtr<T>& instance) {
  HSTRING_HEADER header = {};
  HSTRING hstr = nullptr;
  const UINT32 len = static_cast<UINT32>(wcslen(class_name));
  HRESULT hr = ::WindowsCreateStringReference(class_name, len, &header, &hstr);
  if (FAILED(hr)) return hr;
  ComPtr<IInspectable> inspectable;
  hr = ::RoActivateInstance(hstr, inspectable.GetAddressOf());
  if (FAILED(hr)) return hr;
  return inspectable.As(&instance);
}

bool WaitForStoreOperation(IAsyncOperation<UINT32>* operation) {
  if (!operation) return false;
  ComPtr<IAsyncInfo> info;
  if (FAILED(operation->QueryInterface(IID_PPV_ARGS(info.GetAddressOf())))) {
    return false;
  }
  AsyncStatus status = AsyncStatus::Started;
  if (FAILED(info->get_Status(&status))) {
    return false;
  }
  if (status == AsyncStatus::Started) {
    HANDLE event = ::CreateEventW(nullptr, TRUE, FALSE, nullptr);
    if (!event) return false;
    auto handler = Callback<Implements<RuntimeClassFlags<ClassicCom>,
                                       StoreCompletedHandler, FtmBase>>(
        [event](IAsyncOperation<UINT32>*, AsyncStatus) -> HRESULT {
          ::SetEvent(event);
          return S_OK;
        });
    if (handler && SUCCEEDED(operation->put_Completed(handler.Get()))) {
      ::WaitForSingleObject(event, 1000);
    }
    ::CloseHandle(event);
    if (FAILED(info->get_Status(&status))) {
      return false;
    }
  }
  if (status != AsyncStatus::Completed) {
    return false;
  }
  UINT32 stored = 0;
  return SUCCEEDED(operation->GetResults(&stored));
}

}  // namespace

struct WindowsSmtc::Impl {
  bool ro_initialized = false;
  bool ready = false;
  std::shared_ptr<std::atomic<HWND>> callback_hwnd;
  std::shared_ptr<std::atomic<int64_t>> pending_seek_ms;
  ComPtr<ISystemMediaTransportControls> smtc;
  ComPtr<ISystemMediaTransportControls2> smtc2;
  ComPtr<ISystemMediaTransportControlsDisplayUpdater> updater;
  ComPtr<ISystemMediaTransportControlsTimelineProperties> timeline;
  ComPtr<IRandomAccessStream> thumbnail_stream;
  ComPtr<IRandomAccessStreamReference> thumbnail_ref;
  EventRegistrationToken button_token = {};
  bool button_registered = false;
  EventRegistrationToken seek_token = {};
  bool seek_registered = false;
};

WindowsSmtc::WindowsSmtc() : impl_(std::make_unique<Impl>()) {}

WindowsSmtc::~WindowsSmtc() { Shutdown(); }

bool WindowsSmtc::Initialize(HWND hwnd, UINT button_msg, UINT seek_msg) {
  if (!hwnd || !impl_) return false;
  if (impl_->ready) return true;

  const HRESULT ro_hr = ::RoInitialize(RO_INIT_SINGLETHREADED);
  if (SUCCEEDED(ro_hr)) {
    impl_->ro_initialized = true;
  } else if (ro_hr != RPC_E_CHANGED_MODE) {
    return false;
  }

  ComPtr<ISystemMediaTransportControlsInterop> interop;
  HRESULT hr = GetActivationFactoryForClass(
      RuntimeClass_Windows_Media_SystemMediaTransportControls, interop);
  if (FAILED(hr) || !interop) {
    Shutdown();
    return false;
  }

  hr = interop->GetForWindow(hwnd,
                             IID_PPV_ARGS(impl_->smtc.GetAddressOf()));
  if (FAILED(hr) || !impl_->smtc) {
    Shutdown();
    return false;
  }

  hr = impl_->smtc->get_DisplayUpdater(impl_->updater.GetAddressOf());
  if (FAILED(hr) || !impl_->updater) {
    Shutdown();
    return false;
  }

  impl_->smtc.As(&impl_->smtc2);

  impl_->smtc->put_IsEnabled(FALSE);
  impl_->smtc->put_PlaybackStatus(MediaPlaybackStatus_Closed);

  impl_->callback_hwnd = std::make_shared<std::atomic<HWND>>(hwnd);
  impl_->pending_seek_ms = std::make_shared<std::atomic<int64_t>>(-1);

  auto weak_hwnd = impl_->callback_hwnd;
  auto button_handler = Callback<Implements<RuntimeClassFlags<ClassicCom>,
                                            ButtonPressedHandler, FtmBase>>(
      [weak_hwnd, button_msg](
          ISystemMediaTransportControls*,
          ISystemMediaTransportControlsButtonPressedEventArgs* args) -> HRESULT {
        HWND target = weak_hwnd->load(std::memory_order_acquire);
        if (!target || !args) return S_OK;
        SystemMediaTransportControlsButton button =
            SystemMediaTransportControlsButton_Play;
        if (SUCCEEDED(args->get_Button(&button))) {
          ::PostMessageW(target, button_msg, static_cast<WPARAM>(button), 0);
        }
        return S_OK;
      });
  if (button_handler &&
      SUCCEEDED(impl_->smtc->add_ButtonPressed(button_handler.Get(),
                                               &impl_->button_token))) {
    impl_->button_registered = true;
  } else {
    Shutdown();
    return false;
  }

  if (impl_->smtc2) {
    auto pending_seek = impl_->pending_seek_ms;
    auto seek_handler = Callback<Implements<RuntimeClassFlags<ClassicCom>,
                                            PositionChangeHandler, FtmBase>>(
        [weak_hwnd, pending_seek, seek_msg](
            ISystemMediaTransportControls*,
            IPlaybackPositionChangeRequestedEventArgs* args) -> HRESULT {
          HWND target = weak_hwnd->load(std::memory_order_acquire);
          if (!target || !args) return S_OK;
          TimeSpan requested = {};
          if (SUCCEEDED(args->get_RequestedPlaybackPosition(&requested))) {
            const int64_t ms = (std::max<int64_t>)(
                0, requested.Duration / kTicksPerMillisecond);
            pending_seek->store(ms, std::memory_order_release);
            ::PostMessageW(target, seek_msg, 0, 0);
          }
          return S_OK;
        });
    if (seek_handler &&
        SUCCEEDED(impl_->smtc2->add_PlaybackPositionChangeRequested(
            seek_handler.Get(), &impl_->seek_token))) {
      impl_->seek_registered = true;
    }
  }

  impl_->ready = true;
  return true;
}

void WindowsSmtc::Shutdown() {
  if (!impl_) return;

  if (impl_->callback_hwnd) {
    impl_->callback_hwnd->store(nullptr, std::memory_order_release);
  }

  if (impl_->smtc && impl_->button_registered) {
    impl_->smtc->remove_ButtonPressed(impl_->button_token);
    impl_->button_registered = false;
  }
  if (impl_->smtc2 && impl_->seek_registered) {
    impl_->smtc2->remove_PlaybackPositionChangeRequested(impl_->seek_token);
    impl_->seek_registered = false;
  }

  if (impl_->smtc) {
    impl_->smtc->put_PlaybackStatus(MediaPlaybackStatus_Closed);
    impl_->smtc->put_IsEnabled(FALSE);
  }
  if (impl_->updater) {
    impl_->updater->ClearAll();
    impl_->updater->Update();
  }

  impl_->ready = false;
  impl_->thumbnail_ref.Reset();
  impl_->thumbnail_stream.Reset();
  impl_->timeline.Reset();
  impl_->updater.Reset();
  impl_->smtc2.Reset();
  impl_->smtc.Reset();
  impl_->pending_seek_ms.reset();
  impl_->callback_hwnd.reset();

  if (impl_->ro_initialized) {
    impl_->ro_initialized = false;
    ::RoUninitialize();
  }
}

bool WindowsSmtc::is_ready() const { return impl_ && impl_->ready; }

void WindowsSmtc::UpdateState(const SmtcState& state) {
  if (!is_ready() || !impl_->smtc || !impl_->updater) return;

  if (!state.has_track) {
    impl_->thumbnail_ref.Reset();
    impl_->thumbnail_stream.Reset();
    impl_->smtc->put_IsPlayEnabled(FALSE);
    impl_->smtc->put_IsPauseEnabled(FALSE);
    impl_->smtc->put_IsStopEnabled(FALSE);
    impl_->smtc->put_IsPreviousEnabled(FALSE);
    impl_->smtc->put_IsNextEnabled(FALSE);
    impl_->smtc->put_PlaybackStatus(MediaPlaybackStatus_Closed);
    impl_->smtc->put_IsEnabled(FALSE);
    impl_->updater->ClearAll();
    impl_->updater->Update();
    return;
  }

  impl_->smtc->put_IsEnabled(TRUE);
  impl_->smtc->put_IsPlayEnabled(TRUE);
  impl_->smtc->put_IsPauseEnabled(TRUE);
  impl_->smtc->put_IsStopEnabled(TRUE);
  impl_->smtc->put_IsPreviousEnabled(state.can_previous ? TRUE : FALSE);
  impl_->smtc->put_IsNextEnabled(state.can_next ? TRUE : FALSE);

  MediaPlaybackStatus status = MediaPlaybackStatus_Paused;
  if (state.playing) {
    status = MediaPlaybackStatus_Playing;
  } else if (state.loading) {
    status = MediaPlaybackStatus_Changing;
  } else if (state.completed) {
    status = MediaPlaybackStatus_Stopped;
  }
  impl_->smtc->put_PlaybackStatus(status);

  if (state.clear_cover) {
    impl_->thumbnail_ref.Reset();
    impl_->thumbnail_stream.Reset();
    impl_->updater->put_Thumbnail(nullptr);
  }

  // Type must be set before MusicProperties are populated.
  impl_->updater->put_Type(MediaPlaybackType_Music);

  ComPtr<IMusicDisplayProperties> music;
  if (SUCCEEDED(impl_->updater->get_MusicProperties(music.GetAddressOf())) &&
      music) {
    StackHString title(state.title);
    StackHString artist(state.artist);
    music->put_Title(title.get());
    music->put_Artist(artist.get());

    ComPtr<IMusicDisplayProperties2> music2;
    if (SUCCEEDED(music.As(&music2)) && music2) {
      StackHString album(state.album);
      music2->put_AlbumTitle(album.get());
    }
  }

  impl_->updater->Update();
}

void WindowsSmtc::SetThumbnail(const std::vector<uint8_t>& png_bytes) {
  if (!is_ready() || !impl_->updater) return;

  if (png_bytes.empty()) {
    impl_->thumbnail_ref.Reset();
    impl_->thumbnail_stream.Reset();
    impl_->updater->put_Thumbnail(nullptr);
    impl_->updater->Update();
    return;
  }

  ComPtr<IRandomAccessStream> ras;
  HRESULT hr = ActivateInstanceForClass(
      RuntimeClass_Windows_Storage_Streams_InMemoryRandomAccessStream, ras);
  if (FAILED(hr) || !ras) return;

  ComPtr<IOutputStream> out_stream;
  hr = ras->GetOutputStreamAt(0, out_stream.GetAddressOf());
  if (FAILED(hr) || !out_stream) return;

  ComPtr<IDataWriterFactory> writer_factory;
  hr = GetActivationFactoryForClass(
      RuntimeClass_Windows_Storage_Streams_DataWriter, writer_factory);
  if (FAILED(hr) || !writer_factory) return;

  ComPtr<IDataWriter> writer;
  hr = writer_factory->CreateDataWriter(out_stream.Get(),
                                        writer.GetAddressOf());
  if (FAILED(hr) || !writer) return;

  hr = writer->WriteBytes(static_cast<UINT32>(png_bytes.size()),
                          const_cast<BYTE*>(png_bytes.data()));
  if (FAILED(hr)) return;

  ComPtr<IAsyncOperation<UINT32>> store_op;
  hr = writer->StoreAsync(store_op.GetAddressOf());
  if (FAILED(hr) || !WaitForStoreOperation(store_op.Get())) {
    return;
  }

  // Detach before releasing IDataWriter so the underlying stream stays open.
  ComPtr<IOutputStream> detached;
  writer->DetachStream(detached.GetAddressOf());
  writer.Reset();
  detached.Reset();
  out_stream.Reset();

  hr = ras->Seek(0);
  if (FAILED(hr)) return;

  ComPtr<IRandomAccessStreamReferenceStatics> ref_statics;
  hr = GetActivationFactoryForClass(
      RuntimeClass_Windows_Storage_Streams_RandomAccessStreamReference,
      ref_statics);
  if (FAILED(hr) || !ref_statics) return;

  ComPtr<IRandomAccessStreamReference> stream_ref;
  hr = ref_statics->CreateFromStream(ras.Get(), stream_ref.GetAddressOf());
  if (FAILED(hr) || !stream_ref) return;

  impl_->thumbnail_stream = ras;
  impl_->thumbnail_ref = stream_ref;
  impl_->updater->put_Thumbnail(impl_->thumbnail_ref.Get());
  impl_->updater->Update();
}

void WindowsSmtc::UpdateTimeline(int64_t position_ms, int64_t duration_ms) {
  if (!is_ready() || !impl_->smtc2) return;

  if (!impl_->timeline) {
    if (FAILED(ActivateInstanceForClass(
            RuntimeClass_Windows_Media_SystemMediaTransportControlsTimelineProperties,
            impl_->timeline)) ||
        !impl_->timeline) {
      return;
    }
  }

  const int64_t safe_duration_ms = (std::max<int64_t>)(0, duration_ms);
  const int64_t clamped_pos_ms =
      (std::clamp<int64_t>)(position_ms, 0, safe_duration_ms);
  const TimeSpan zero = {0};
  const TimeSpan end_time = {safe_duration_ms * kTicksPerMillisecond};
  const TimeSpan position = {clamped_pos_ms * kTicksPerMillisecond};

  impl_->timeline->put_StartTime(zero);
  impl_->timeline->put_MinSeekTime(zero);
  impl_->timeline->put_EndTime(end_time);
  impl_->timeline->put_MaxSeekTime(end_time);
  impl_->timeline->put_Position(position);
  impl_->smtc2->UpdateTimelineProperties(impl_->timeline.Get());
}

std::optional<int64_t> WindowsSmtc::TakePendingSeekMs() {
  if (!impl_ || !impl_->pending_seek_ms) return std::nullopt;
  const int64_t value =
      impl_->pending_seek_ms->exchange(-1, std::memory_order_acq_rel);
  if (value < 0) return std::nullopt;
  return value;
}

const char* WindowsSmtc::ActionNameForButton(WPARAM button) {
  switch (static_cast<SystemMediaTransportControlsButton>(button)) {
    case SystemMediaTransportControlsButton_Play:
      return "play";
    case SystemMediaTransportControlsButton_Pause:
      return "pause";
    case SystemMediaTransportControlsButton_Stop:
      return "stop";
    case SystemMediaTransportControlsButton_Next:
      return "next";
    case SystemMediaTransportControlsButton_Previous:
      return "previous";
    default:
      return nullptr;
  }
}
