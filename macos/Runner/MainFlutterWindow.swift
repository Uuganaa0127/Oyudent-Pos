import Cocoa
import AVFoundation
import IOKit.hid
import PDFKit
import FlutterMacOS
import Security

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    MessengerKeychain.install(on: flutterViewController.engine.binaryMessenger)
    OllamaLauncher.install(on: flutterViewController.engine.binaryMessenger)
    BarcodeCamera.install(on: flutterViewController.engine.binaryMessenger)

    let printing = FlutterMethodChannel(name: "oyudent/printing", binaryMessenger: flutterViewController.engine.binaryMessenger)
    printing.setMethodCallHandler { call, reply in
      guard call.method == "print" else { reply(FlutterMethodNotImplemented); return }
      guard let args = call.arguments as? [String: Any],
            let bytes = args["pdf"] as? FlutterStandardTypedData,
            let document = PDFDocument(data: bytes.data),
            let settings = NSPrintInfo.shared.copy() as? NSPrintInfo else {
        reply(FlutterError(code: "document", message: "Invalid receipt", details: nil)); return
      }
      settings.paperSize = args["cutSheet"] as? Bool == true ? NSSize(width: 420, height: 595) : NSSize(width: 595, height: 842)
      settings.orientation = (args["landscape"] as? Bool == true) ? .landscape : .portrait
      guard let operation = document.printOperation(for: settings, scalingMode: .pageScaleToFit, autoRotate: true) else {
        reply(FlutterError(code: "printer", message: "Print operation unavailable", details: nil)); return
      }
      operation.jobTitle = args["title"] as? String ?? "Oyudent POS"
      operation.showsPrintPanel = true
      reply(operation.run())
    }

    super.awakeFromNib()
  }
}

private enum OllamaLauncher {
  static func install(on messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "oyudent/ollama-launch", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, reply in
      let workspace = NSWorkspace.shared
      let configuration = NSWorkspace.OpenConfiguration()
      let finish: (NSRunningApplication?, Error?) -> Void = { app, error in
        DispatchQueue.main.async { reply(app != nil && error == nil) }
      }
      switch call.method {
      case "start":
        let identifier = "com.electron.ollama"
        let installed = URL(fileURLWithPath: "/Applications/Ollama.app", isDirectory: true)
        let candidate: URL?
        if Bundle(url: installed)?.bundleIdentifier == identifier {
          candidate = installed
        } else {
          candidate = workspace.urlForApplication(withBundleIdentifier: identifier)
        }
        guard let app = candidate, app.isFileURL, app.lastPathComponent == "Ollama.app" else {
          reply(false)
          return
        }
        workspace.openApplication(at: app, configuration: configuration, completionHandler: finish)
      case "installer":
        guard let url = URL(string: "https://ollama.com/download/Ollama.dmg") else {
          reply(false)
          return
        }
        workspace.open(url, configuration: configuration, completionHandler: finish)
      default:
        reply(FlutterMethodNotImplemented)
      }
    }
  }
}

private enum MessengerKeychain {
  private static let queue = DispatchQueue(label: "com.oyudent.pos.messenger-keychain")
  private static let limit = 5 * 512
  // Send only the status number back to the POS. Never include query arguments
  // or any native error dictionary, which may contain credential data.
  private static func failure(_ status: OSStatus = errSecParam) -> FlutterError {
    FlutterError(code: "vault", message: "Messenger credential unavailable.", details: Int(status))
  }

  static func install(on messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "oyudent/messenger-keychain", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, reply in
      guard let args = call.arguments as? [String: Any],
            let target = args["target"] as? String,
            target.range(of: #"\AOyudentPOS:Messenger:v1:[0-9a-f]{64}\z"#,
                         options: .regularExpression) != nil else {
        reply(failure())
        return
      }
      // A locked Keychain may prompt. Keep both branch requests in order
      // without blocking the register's UI while waiting for macOS.
      queue.async {
        let result = perform(call.method, target: target, args: args)
        DispatchQueue.main.async { reply(result) }
      }
    }
  }

  private static func perform(_ method: String, target: String, args: [String: Any]) -> Any? {
    // Use the local macOS file Keychain. Omit both kSecAttrSynchronizable
    // and kSecUseDataProtectionKeychain. Synchronization defaults to off and
    // this locally signed build has no data-protection access group.
    let identity: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "com.oyudent.pos.messenger.v1",
      kSecAttrAccount as String: target,
    ]
    switch method {
    case "read":
      var query = identity
      query[kSecReturnData as String] = true
      query[kSecMatchLimit as String] = kSecMatchLimitOne
      var item: CFTypeRef?
      let status = SecItemCopyMatching(query as CFDictionary, &item)
      if status == errSecItemNotFound { return nil }
      guard status == errSecSuccess else { return failure(status) }
      guard let data = item as? Data, !data.isEmpty, data.count <= limit else {
        return failure(errSecDecode)
      }
      return FlutterStandardTypedData(bytes: data)
    case "write":
      guard let bytes = args["bytes"] as? FlutterStandardTypedData,
            bytes.type == .uInt8, !bytes.data.isEmpty, bytes.data.count <= limit else {
        return failure()
      }
      let buffer = NSMutableData(data: bytes.data)
      defer { buffer.resetBytes(in: NSRange(location: 0, length: buffer.length)) }
      var entry = identity
      entry[kSecValueData as String] = buffer
      entry[kSecAttrLabel as String] = "Oyudent POS Messenger"
      var status = SecItemAdd(entry as CFDictionary, nil)
      if status == errSecDuplicateItem {
        // Update only this cashier's exact branch item. Keep its existing
        // access controls intact even if a replacement is refused.
        let changes = [kSecValueData as String: buffer]
        status = SecItemUpdate(identity as CFDictionary, changes as CFDictionary)
      }
      guard status == errSecSuccess else { return failure(status) }
      return true
    case "remove":
      let status = SecItemDelete(identity as CFDictionary)
      guard status == errSecSuccess || status == errSecItemNotFound else { return failure(status) }
      return true
    default:
      return FlutterMethodNotImplemented
    }
  }
}

/// All capture, switching, and frame delivery share a serial queue. Device
/// discovery never opens an input. Only the current scan may request video.
private final class BarcodeCamera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
  private let queue = DispatchQueue(label: "com.oyudent.pos.barcode-camera", qos: .userInitiated)
  private var sessionID: Int?
  private var pending: (token: UUID, reply: FlutterResult)?
  private var capture: (session: AVCaptureSession, camera: AVCaptureDevice, output: AVCaptureVideoDataOutput)?
  private var latest: CVPixelBuffer?

  static func install(on messenger: FlutterBinaryMessenger) {
    let scanner = BarcodeCamera()
    let channel = FlutterMethodChannel(name: "oyudent/scanner", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, reply in
      scanner.queue.async {
        scanner.handle(call.method, args: call.arguments as? [String: Any] ?? [:]) { value in
          DispatchQueue.main.async { reply(value) }
        }
      }
    }
  }

  private static func cameras() -> [AVCaptureDevice] {
    let types: [AVCaptureDevice.DeviceType]
    if #available(macOS 14, *) {
      types = [.builtInWideAngleCamera, .external, .continuityCamera]
    } else {
      types = [.builtInWideAngleCamera, .externalUnknown]
    }
    return AVCaptureDevice.DiscoverySession(
      deviceTypes: types, mediaType: .video, position: .unspecified
    ).devices.filter { $0.isConnected }
  }

  // Inspect public device metadata only. Never open a keyboard or install an
  // event tap. Generic keyboard-mode readers still work via Flutter text input.
  private static func readers() -> [String] {
    var iterator: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOHIDDevice"), &iterator)
            == KERN_SUCCESS else { return [] }
    defer { IOObjectRelease(iterator) }
    var names = Set<String>()
    while true {
      let entry = IOIteratorNext(iterator)
      if entry == 0 { break }
      defer { IOObjectRelease(entry) }
      func property(_ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
      }
      let name = (property(kIOHIDProductKey) as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      let usage = property(kIOHIDPrimaryUsagePageKey) as? Int
      let pairs = property(kIOHIDDeviceUsagePairsKey) as? [[String: Any]] ?? []
      if usage == kHIDPage_BarCodeScanner ||
          pairs.contains(where: { $0[kIOHIDDeviceUsagePageKey] as? Int == kHIDPage_BarCodeScanner }) ||
          name.range(of: #"(?i)bar[ -]?code|(?:^|\s)(?:QR|HID|USB|BT) scanner\b"#, options: .regularExpression) != nil {
        names.insert(name.isEmpty ? "HID Barcode Scanner" : name)
      }
    }
    return names.sorted()
  }

  private func error(_ code: String) -> FlutterError {
    FlutterError(code: code, message: nil, details: nil)
  }

  private func handle(_ method: String, args: [String: Any], reply: @escaping FlutterResult) {
    if method == "devices" {
      let cameras = Self.cameras().map { ["id": $0.uniqueID, "name": $0.localizedName] }
      reply(["cameras": cameras, "readers": Self.readers()])
      return
    }
    guard let id = args["session"] as? Int else { reply(error("arguments")); return }
    switch method {
    case "start":
      guard let cameraID = args["cameraId"] as? String else { reply(error("arguments")); return }
      close()
      guard let camera = Self.cameras().first(where: { $0.uniqueID == cameraID }) else {
        reply(error("unavailable"))
        return
      }
      sessionID = id
      let token = UUID()
      pending = (token, reply)
      AVCaptureDevice.requestAccess(for: .video) { allowed in
        self.queue.async {
          // The cashier might switch cameras or close the dialog during the permission prompt.
          guard self.pending?.token == token else { return }
          self.pending = nil
          let failure = allowed ? self.open(camera) : "permission"
          if let failure = failure {
            self.close()
            reply(self.error(failure))
          } else {
            reply(nil)
          }
        }
      }
    case "frame":
      guard id == sessionID else { reply(error("disconnected")); return }
      guard let current = capture, current.session.isRunning, current.camera.isConnected else {
        close()
        reply(error("disconnected"))
        return
      }
      guard let buffer = latest else { reply(nil); return }
      latest = nil
      reply(Self.frame(buffer))
    case "stop":
      if id == sessionID { close() }
      reply(nil)
    default:
      reply(FlutterMethodNotImplemented)
    }
  }

  private func open(_ camera: AVCaptureDevice) -> String? {
    guard camera.isConnected else { return "disconnected" }
    let session = AVCaptureSession()
    guard let input = try? AVCaptureDeviceInput(device: camera), session.canAddInput(input) else {
      return "busy"
    }
    session.addInput(input)
    for preset: AVCaptureSession.Preset in [.hd1280x720, .vga640x480, .medium] {
      if session.canSetSessionPreset(preset) {
        session.sessionPreset = preset
        break
      }
    }
    let output = AVCaptureVideoDataOutput()
    guard session.canAddOutput(output) else { return "unavailable" }
    session.addOutput(output)
    let formats = [kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
                   kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_32BGRA]
    guard let format = formats.first(where: output.availableVideoPixelFormatTypes.contains) else {
      return "unavailable"
    }
    output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: format]
    output.alwaysDiscardsLateVideoFrames = true
    output.setSampleBufferDelegate(self, queue: queue)
    capture = (session, camera, output)
    session.startRunning()
    return session.isRunning ? nil : "busy"
  }

  private func close() {
    sessionID = nil
    pending?.reply(error("disconnected"))
    pending = nil
    capture?.output.setSampleBufferDelegate(nil, queue: nil)
    capture?.session.stopRunning()
    capture = nil
    latest = nil
  }

  func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                     from connection: AVCaptureConnection) {
    guard capture?.output === output else { return }
    latest = CMSampleBufferGetImageBuffer(sampleBuffer)
  }

  // Copy only on demand. NV12's first plane holds luma, often with padded rows.
  // Some USB cameras expose BGRA only. Bound both the preview and decode work.
  private static func frame(_ buffer: CVPixelBuffer) -> [String: Any]? {
    guard CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return nil }
    defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
    let format = CVPixelBufferGetPixelFormatType(buffer)
    let planar = format == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange ||
      format == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
    guard planar || format == kCVPixelFormatType_32BGRA else { return nil }
    let address = planar ? CVPixelBufferGetBaseAddressOfPlane(buffer, 0) : CVPixelBufferGetBaseAddress(buffer)
    guard let base = address?.assumingMemoryBound(to: UInt8.self) else { return nil }
    let stride = planar ? CVPixelBufferGetBytesPerRowOfPlane(buffer, 0) : CVPixelBufferGetBytesPerRow(buffer)
    let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
    let step = max(1, (w + 1279) / 1280, (h + 719) / 720)
    let width = w / step, height = h / step
    guard width > 0, height > 0 else { return nil }
    var bytes = Data(count: width * height)
    bytes.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) in
      let pixels = raw.bindMemory(to: UInt8.self).baseAddress!
      for y in 0..<height {
        let src = base + y * step * stride
        let dst = pixels + y * width
        if planar && step == 1 {
          dst.update(from: src, count: width)
        } else if planar {
          for x in 0..<width { dst[x] = src[x * step] }
        } else {
          for x in 0..<width {
            let p = src + x * step * 4
            let red = Int(p[2]) * 77, green = Int(p[1]) * 150, blue = Int(p[0]) * 29
            dst[x] = UInt8((red + green + blue) >> 8)
          }
        }
      }
    }
    return ["width": width, "height": height, "bytes": FlutterStandardTypedData(bytes: bytes)]
  }
}
