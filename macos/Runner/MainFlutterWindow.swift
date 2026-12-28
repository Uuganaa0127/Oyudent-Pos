import Cocoa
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
