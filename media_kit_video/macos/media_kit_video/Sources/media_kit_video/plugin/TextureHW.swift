import FlutterMacOS
import OpenGL.GL
import OpenGL.GL3

#if SWIFT_PACKAGE
  import Mpv
#endif

// MPV_RENDER_PARAM_RENDERER (char*) from libmpv client API 2.7; by number, as
// the plugin may build against older headers. Since 2.7 libmpv picks gpu-next
// when this is absent; older libmpv ignores it and draws with gpu.
private let kRenderParamRenderer = mpv_render_param_type(rawValue: 23)
// MPV_MAKE_VERSION(2, 7); the macro is not visible to Swift.
private let kRendererSelectionApiVersion: UInt = (2 << 16) | 7
private let kRendererGpu = "gpu"
private let kRendererGpuNext = "gpu-next"

class TextureHW: NSObject, FlutterTexture, ResizableTextureProtocol {
  typealias UpdateCallback = () -> Void

  private let handle: OpaquePointer
  private let requestedRenderer: String
  private let updateCallback: UpdateCallback
  private let pixelFormat: CGLPixelFormatObj
  private let context: CGLContextObj
  private let textureCache: CVOpenGLTextureCache
  private var renderContext: OpaquePointer?
  private var redraw = false
  private var textureContexts = SwappableObjectManager<TextureGLContext>(
    objects: [],
    skipCheckArgs: true
  )

  init(
    handle: OpaquePointer,
    renderer: String = "gpu",
    updateCallback: @escaping UpdateCallback
  ) {
    self.handle = handle
    self.requestedRenderer = renderer
    self.updateCallback = updateCallback
    self.pixelFormat = OpenGLHelpers.createPixelFormat()
    self.context = OpenGLHelpers.createContext(pixelFormat)
    self.textureCache = OpenGLHelpers.createTextureCache(context, pixelFormat)

    super.init()

    self.initMPV()
  }

  deinit {
    disposePixelBuffer()
    dispose()
    OpenGLHelpers.deleteTextureCache(textureCache)
    OpenGLHelpers.deletePixelFormat(pixelFormat)

    // Deleting the context may cause potential RAM or VRAM memory leaks, as it
    // is used in the `deinit` method of the `TextureGLContext`.
    // Potential fix: use a counter, and delete it only when the counter reaches
    // zero
    OpenGLHelpers.deleteContext(context)
  }

  func copyPixelBuffer() -> Unmanaged<CVPixelBuffer>? {
    let textureContext = textureContexts.current
    if textureContext == nil {
      return nil
    }

    return Unmanaged.passRetained(textureContext!.pixelBuffer)
  }

  private func initMPV() {
    CGLSetCurrentContext(context)
    defer {
      OpenGLHelpers.checkError("initMPV")
      CGLSetCurrentContext(nil)
    }

    let api = UnsafeMutableRawPointer(
      mutating: (MPV_RENDER_API_TYPE_OPENGL as NSString).utf8String
    )
    var procAddress = mpv_opengl_init_params(
      get_proc_address: {
        (ctx, name) in
        return TextureHW.getProcAddress(ctx, name)
      },
      get_proc_address_ctx: nil
    )

    // |renderer| nil: leave the choice to libmpv.
    func create(_ renderer: String?) -> CInt {
      return withUnsafeMutableBytes(of: &procAddress) { procAddress in
        let initParams = procAddress.baseAddress.map {
          UnsafeMutableRawPointer($0)
        }
        func createWith(_ rendererName: UnsafePointer<CChar>?) -> CInt {
          var params: [mpv_render_param] = [
            mpv_render_param(type: MPV_RENDER_PARAM_API_TYPE, data: api),
            mpv_render_param(
              type: MPV_RENDER_PARAM_OPENGL_INIT_PARAMS,
              data: initParams
            ),
            mpv_render_param(
              type: rendererName != nil
                ? kRenderParamRenderer : MPV_RENDER_PARAM_INVALID,
              data: rendererName.map { UnsafeMutableRawPointer(mutating: $0) }
            ),
            mpv_render_param(),
          ]
          return mpv_render_context_create(&renderContext, handle, &params)
        }
        guard let renderer = renderer else {
          return createWith(nil)
        }
        return renderer.withCString { createWith($0) }
      }
    }

    var renderer = kRendererGpu
    var error: CInt
    if mpv_client_api_version() < kRendererSelectionApiVersion {
      if requestedRenderer != kRendererGpu {
        NSLog(
          "media_kit: VideoOutput: renderer \(requestedRenderer) needs libmpv client API 2.7; using gpu"
        )
      }
      error = create(nil)
    } else {
      if requestedRenderer == kRendererGpuNext {
        renderer = kRendererGpuNext
      } else if requestedRenderer != kRendererGpu {
        NSLog(
          "media_kit: VideoOutput: unknown renderer \(requestedRenderer); using gpu"
        )
      }
      error = create(renderer)
      if error < 0 && renderer == kRendererGpuNext {
        NSLog(
          "media_kit: VideoOutput: gpu-next renderer failed: \(String(cString: mpv_error_string(error))); falling back to gpu"
        )
        renderer = kRendererGpu
        error = create(renderer)
      }
    }
    MPVHelpers.checkError(error)

    // For the app's diagnostics: "gpu" or "gpu-next".
    mpv_set_property_string(handle, "user-data/media-kit/renderer", renderer)
    NSLog("media_kit: VideoOutput: Using OpenGL rendering (\(renderer) renderer).")

    mpv_render_context_set_update_callback(
      renderContext,
      { (ctx) in
        let that = unsafeBitCast(ctx, to: TextureHW.self)
        DispatchQueue.main.async {
          that.updateCallback()
        }
      },
      UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())
    )
  }

  // mpv aborts when its handle is destroyed while a render context still
  // exists, so disposal frees it instead of waiting for Flutter to release
  // this texture.
  func dispose() {
    if renderContext == nil {
      return
    }

    CGLSetCurrentContext(context)
    defer {
      OpenGLHelpers.checkError("dispose")
      CGLSetCurrentContext(nil)
    }

    mpv_render_context_set_update_callback(renderContext, nil, nil)
    mpv_render_context_free(renderContext)
    renderContext = nil
  }

  func resize(_ size: CGSize) {
    if size.width == 0 || size.height == 0 {
      return
    }

    NSLog("TextureGL: resize: \(size.width)x\(size.height)")
    createPixelBuffer(size)
  }

  private func createPixelBuffer(_ size: CGSize) {
    disposePixelBuffer()

    textureContexts.reinit(
      objects: [
        TextureGLContext(
          context: context,
          textureCache: textureCache,
          size: size
        ),
        TextureGLContext(
          context: context,
          textureCache: textureCache,
          size: size
        ),
        TextureGLContext(
          context: context,
          textureCache: textureCache,
          size: size
        ),
      ],
      skipCheckArgs: true
    )
    redraw = true
  }

  private func disposePixelBuffer() {
    textureContexts.reinit(objects: [], skipCheckArgs: true)
  }

  func render(_ size: CGSize) -> Bool {
    if renderContext == nil {
      return false
    }

    CGLSetCurrentContext(context)
    defer {
      OpenGLHelpers.checkError("render")
      CGLSetCurrentContext(nil)
    }

    // mpv also notifies without a new frame, and rendering the current one
    // again repeats the whole shader chain; new pixel buffers still need it
    // drawn. The update runs with the context current, since it can load the
    // hardware decoding interop.
    let update = mpv_render_context_update(renderContext)
    if update & UInt64(MPV_RENDER_UPDATE_FRAME.rawValue) == 0 && !redraw {
      return false
    }

    let textureContext = textureContexts.nextAvailable()
    if textureContext == nil {
      return false
    }
    redraw = false

    glBindFramebuffer(GLenum(GL_FRAMEBUFFER), textureContext!.frameBuffer)
    defer {
      glBindFramebuffer(GLenum(GL_FRAMEBUFFER), 0)
    }

    var fbo = mpv_opengl_fbo(
      fbo: Int32(textureContext!.frameBuffer),
      w: Int32(size.width),
      h: Int32(size.height),
      internal_format: 0
    )
    let fboPtr = withUnsafeMutablePointer(to: &fbo) { $0 }

    var params: [mpv_render_param] = [
      mpv_render_param(type: MPV_RENDER_PARAM_OPENGL_FBO, data: fboPtr),
      mpv_render_param(type: MPV_RENDER_PARAM_INVALID, data: nil),
    ]
    mpv_render_context_render(renderContext, &params)

    glFlush()

    textureContexts.pushAsReady(textureContext!)
    return true
  }

  static private func getProcAddress(
    _ ctx: UnsafeMutableRawPointer?,
    _ name: UnsafePointer<Int8>?
  ) -> UnsafeMutableRawPointer? {
    let symbol: CFString = CFStringCreateWithCString(
      kCFAllocatorDefault,
      name,
      kCFStringEncodingASCII
    )
    let indentifier = CFBundleGetBundleWithIdentifier(
      "com.apple.opengl" as CFString
    )
    let addr = CFBundleGetFunctionPointerForName(indentifier, symbol)

    if addr == nil {
      NSLog("Cannot get OpenGL function pointer!")
    }
    return addr
  }
}
