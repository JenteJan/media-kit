// This file is a part of media_kit
// (https://github.com/media-kit/media-kit).
//
// Copyright © 2021 & onwards, Hitesh Kumar Saini <saini123hitesh@gmail.com>.
// All rights reserved.
// Use of this source code is governed by MIT license that can be found in the
// LICENSE file.
#pragma once

#include <d3d11.h>
#include <dxgi1_2.h>
#include <wrl/client.h>
#include <wrl/wrappers/corewrappers.h>

#include <deque>
#include <memory>
#include <mutex>

class D3D11SurfaceManager {
 public:
  struct Surface {
    Microsoft::WRL::ComPtr<ID3D11Texture2D> texture;
    HANDLE handle = nullptr;  // Borrowed legacy DXGI handle, owned by texture.
    // Whether Flutter took this surface. Set on the raster thread while it
    // holds a reference; read by |D3D11SurfacePool| once none is left.
    bool shown = false;
  };

  explicit D3D11SurfaceManager(IDXGIAdapter* adapter);
  ID3D11Device* device() const { return device_.Get(); }
  // |format| is B8G8R8A8_UNORM, or R16G16B16A16_FLOAT for HDR output.
  std::shared_ptr<Surface> CreateSurface(
      int width,
      int height,
      DXGI_FORMAT format = DXGI_FORMAT_B8G8R8A8_UNORM,
      bool shared = true) const;
  void WaitForWrites();

 private:
  Microsoft::WRL::ComPtr<ID3D11Device> device_;
  Microsoft::WRL::ComPtr<IDXGIDevice2> dxgi_;
  Microsoft::WRL::Wrappers::Event completed_;
};

// Shared surfaces of one size and format, used again instead of one new
// texture (and one new shared handle) per frame. |Acquire| hands out a
// surface whose last reference - the rendering worker's |latest| or the
// raster thread's |imported| - gives it back, from either thread. A surface
// Flutter never took is drawn into again first. Of those it took, the one
// given back longest ago is next, and one more stays back as a spare, so a
// surface Flutter drew the frame before last with is not drawn into while
// that frame may still be on the GPU: about four surfaces in all, three when
// Flutter draws no frames (a minimised window). Surfaces still out when the
// pool goes are freed by their last owner.
class D3D11SurfacePool
    : public std::enable_shared_from_this<D3D11SurfacePool> {
 public:
  // |manager| outlives every |Acquire| call (rendering worker only).
  D3D11SurfacePool(const D3D11SurfaceManager* manager,
                   int width,
                   int height,
                   DXGI_FORMAT format);

  std::shared_ptr<D3D11SurfaceManager::Surface> Acquire();

 private:
  using Surface = D3D11SurfaceManager::Surface;

  void Return(std::unique_ptr<Surface> surface);

  const D3D11SurfaceManager* manager_;
  const int width_;
  const int height_;
  const DXGI_FORMAT format_;
  std::mutex mutex_;
  // Never shown first, then the shown ones, oldest first.
  std::deque<std::unique_ptr<Surface>> free_;
};
