// This file is a part of media_kit
// (https://github.com/media-kit/media-kit).
//
// Copyright © 2021 & onwards, Hitesh Kumar Saini <saini123hitesh@gmail.com>.
// All rights reserved.
// Use of this source code is governed by MIT license that can be found in the
// LICENSE file.

#ifndef VIDEO_OUTPUT_H_
#define VIDEO_OUTPUT_H_

#include <atomic>
#include <optional>
#include <string>
#include <vector>

#include <client.h>
#include <render.h>
#include <render_d3d11.h>

#include <future>
#include <memory>

#include <flutter/method_channel.h>
#include <flutter/plugin_registrar_windows.h>
#include <flutter/standard_method_codec.h>

#include "d3d11_hdr_encoder.h"
#include "d3d11_surface_manager.h"
#include "thread_pool.h"
#include "video_frame_size.h"

typedef struct _VideoOutputConfiguration {
  std::optional<int64_t> width;
  std::optional<int64_t> height;
  // Try D3D11 first when this flag is true. Fall back to software if setup fails.
  // The mpv hwdec option controls video decoding.
  bool enable_hardware_acceleration;
  // mpv's renderer for D3D11 output, "gpu" or "gpu-next"; libmpv client API
  // 2.7 and newer only. See |VideoOutput::CreateD3D11RenderContext|.
  std::string renderer;

  _VideoOutputConfiguration(std::optional<int64_t> width = std::nullopt,
                            std::optional<int64_t> height = std::nullopt,
                            bool enable_hardware_acceleration = true,
                            std::string renderer = "gpu")
      : width(width),
        height(height),
        enable_hardware_acceleration(enable_hardware_acceleration),
        renderer(std::move(renderer)) {}
} VideoOutputConfiguration;

class VideoOutput {
 public:
  // Create and destroy this output outside the rendering worker.
  // Both operations wait for tasks on that worker.
  // Keep the pool alive until destruction ends.
  VideoOutput(int64_t handle,
              VideoOutputConfiguration configuration,
              flutter::TextureRegistrar* registrar,
              ThreadPool* thread_pool_ref,
              const std::atomic<bool>* shutting_down = nullptr,
              IDXGIAdapter* adapter = nullptr);

  ~VideoOutput();

  // The rendering worker reports the texture ID, width, and height.
  // Send platform messages from the Flutter platform thread.
  void SetTextureUpdateCallback(
      std::function<void(int64_t, int64_t, int64_t)> callback);

  // Pass nullopt to use the video dimension for that axis.
  // The rendering worker resizes and redraws the frame even during pause.
  void SetSize(std::optional<int64_t> width, std::optional<int64_t> height);

  // HDR output (see |D3D11HdrEncoder|): only with D3D11 rendering on an
  // engine that exports FlutterDesktopEngineSupportsHdr. |window| is the
  // Flutter window, whose display's luminance sets the brightness. Waits for
  // the rendering worker; returns whether the output is now in the requested
  // mode.
  bool SetHdr(bool enabled, HWND window);

  // Where an HDR film's paper white (BT.2408 reference white) is drawn, in
  // nits. 203 shows the film as mastered; higher brightens the whole picture
  // for a bright room, highlights getting what headroom the panel has left.
  // Kept while SDR, applied whenever HDR is on.
  void SetHdrPaperWhite(float nits, HWND window);

 private:
  struct Frame {
    media_kit::VideoFrameSize size;
    // Half-float surfaces with extended sRGB for HDR, else BGRA.
    bool hdr = false;
    std::shared_ptr<D3D11SurfaceManager::Surface> first_target;
    // The rendering worker publishes latest atomically.
    // Only the Flutter raster thread uses imported and the GPU descriptor.
    std::shared_ptr<D3D11SurfaceManager::Surface> latest;
    std::shared_ptr<D3D11SurfaceManager::Surface> imported;
    std::vector<uint8_t> pixels;
    std::mutex pixels_mutex;
    FlutterDesktopGpuSurfaceDescriptor gpu_descriptor{};
    FlutterDesktopPixelBuffer pixel_descriptor{};
  };
  struct TextureRegistration {
    int64_t id = -1;
    std::shared_ptr<Frame> frame;
    std::unique_ptr<flutter::TextureVariant> variant;
  };

  // Whether mpv has a new frame, or the current one has to be drawn again
  // (a new texture, a new size, a new HDR level). mpv also calls back without
  // a new frame, about twice per frame while a film plays; drawing on each
  // repeated the whole shader chain and Flutter's compositing.
  bool NeedsRender();

  // Points mpv's tone mapping at the headroom the display has above the
  // user's SDR brightness, and sets |hdr_scale_|. Rendering worker only.
  void ApplyHdrBrightness();

  // |SetHdr| on the rendering worker.
  bool SwitchHdr(bool enabled, HWND window);

  // Creates |render_context_| on |surface_manager_|'s device with the
  // |requested| renderer where libmpv can select one (client API 2.7), else
  // with the only one it has, "gpu". A "gpu-next" that fails to start falls
  // back to "gpu". Returns the renderer drawing; throws if none starts.
  std::string CreateD3D11RenderContext(const std::string& requested);

  void RetireTexture();
  void CleanUp();
  void NotifyRender();

  void Render();

  void CheckAndResize();

  void Resize(
      int64_t required_width,
      int64_t required_height,
      std::shared_ptr<D3D11SurfaceManager::Surface> first_target = nullptr);

  std::optional<media_kit::VideoFrameSize> GetVideoSize();

  std::optional<int64_t> width_ = std::nullopt;
  std::optional<int64_t> height_ = std::nullopt;
  VideoOutputConfiguration configuration_ = VideoOutputConfiguration{};

  mpv_handle* handle_ = nullptr;
  mpv_render_context* render_context_ = nullptr;
  flutter::TextureRegistrar* registrar_ = nullptr;
  ThreadPool* thread_pool_ref_ = nullptr;
  // The manager outlives its outputs. Unregister callbacks retain retired textures.
  // During shutdown, let the platform thread return to the engine.
  // The engine can then finish the callbacks.
  const std::atomic<bool>* shutting_down_ = nullptr;
  // Use this lock to stop new render requests before teardown.
  std::mutex notification_mutex_;
  bool render_queued_ = false;  // Protected by notification_mutex_.
  std::atomic<bool> destroyed_{false};
  std::unique_ptr<D3D11SurfaceManager> surface_manager_;
  // Frame surfaces of the current texture's size and format; rendering
  // worker only. Replaced by |Resize|.
  std::shared_ptr<D3D11SurfacePool> surface_pool_;
  // The current frame must be drawn even without a new one from mpv.
  bool redraw_ = true;
  // HDR state; rendering worker only.
  bool hdr_ = false;
  HWND window_ = nullptr;
  std::unique_ptr<D3D11HdrEncoder> hdr_encoder_;
  // mpv's linear light, before the encode pass.
  std::shared_ptr<D3D11SurfaceManager::Surface> hdr_source_;
  media_kit::VideoFrameSize hdr_source_size_{0, 0};
  float hdr_scale_ = 1.0f;
  float hdr_paper_white_ = 203.0f;
  // Frames since |ApplyHdrBrightness| last looked at the display.
  int hdr_frames_ = 0;
  // The target-peak last handed to mpv, in mpv's nits; 0 for none.
  int hdr_target_peak_ = 0;
  bool software_ = false;
  int software_rotation_ = 0;
  std::vector<uint8_t> unrotated_pixels_;
  std::shared_ptr<TextureRegistration> texture_;
  // Each unregister callback retains only its own texture registration.
  std::vector<std::future<void>> retirements_;
  // Report the first texture. Report later changes to the texture or its size.
  std::function<void(int64_t, int64_t, int64_t)> texture_update_callback_ =
      [](int64_t, int64_t, int64_t) {};
};

#endif  // VIDEO_OUTPUT_H_
