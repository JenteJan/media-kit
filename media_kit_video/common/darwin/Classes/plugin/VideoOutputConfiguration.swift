public class VideoOutputConfiguration {
  public let width: Int64?
  public let height: Int64?
  public let enableHardwareAcceleration: Bool
  // mpv renderer for hardware output: "gpu" or "gpu-next".
  public let renderer: String

  init(
    width: Int64?,
    height: Int64?,
    enableHardwareAcceleration: Bool,
    renderer: String = "gpu"
  ) {
    self.width = width
    self.height = height
    self.enableHardwareAcceleration = enableHardwareAcceleration
    self.renderer = renderer
  }

  public static func fromDict(_ dict: [String: Any])
    -> VideoOutputConfiguration
  {
    let widthStr = dict["width"] as! String
    let heightStr = dict["height"] as! String
    let enableHardwareAcceleration =
      dict["enableHardwareAcceleration"] as! Bool
    // Absent from callers that predate the option: keep the default.
    let renderer = dict["renderer"] as? String ?? "gpu"

    let width: Int64? = Int64(widthStr)
    let height: Int64? = Int64(heightStr)

    return VideoOutputConfiguration(
      width: width,
      height: height,
      enableHardwareAcceleration: enableHardwareAcceleration,
      renderer: renderer
    )
  }
}
