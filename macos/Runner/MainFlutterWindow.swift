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

private enum MessengerKeychain {
  private static let queue = DispatchQueue(label: "com.oyudent.pos.messenger-keychain")
  private static let limit = 5 * 512
  private static var unavailable: FlutterError {
    FlutterError(code: "vault", message: "Messenger credential unavailable.", details: nil)
  }

  static func install(on messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "oyudent/messenger-keychain", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, reply in
      guard let args = call.arguments as? [String: Any],
            let target = args["target"] as? String,
            target.range(of: #"\AOyudentPOS:Messenger:v1:[0-9a-f]{64}\z"#,
                         options: .regularExpression) != nil else {
        reply(unavailable)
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
    // Use the user's local login Keychain. No iCloud synchronization or
    // shared access group is needed for a locally signed desktop build.
    var query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "com.oyudent.pos.messenger.v1",
      kSecAttrAccount as String: target,
      kSecAttrSynchronizable as String: false,
    ]
    switch method {
    case "read":
      query[kSecReturnData as String] = true
      query[kSecMatchLimit as String] = kSecMatchLimitOne
      var item: CFTypeRef?
      let status = SecItemCopyMatching(query as CFDictionary, &item)
      if status == errSecItemNotFound { return nil }
      guard status == errSecSuccess, let data = item as? Data,
            !data.isEmpty, data.count <= limit else { return unavailable }
      return FlutterStandardTypedData(bytes: data)
    case "write":
      guard let bytes = args["bytes"] as? FlutterStandardTypedData,
            bytes.type == .uInt8, !bytes.data.isEmpty, bytes.data.count <= limit else {
        return unavailable
      }
      let buffer = NSMutableData(data: bytes.data)
      defer { buffer.resetBytes(in: NSRange(location: 0, length: buffer.length)) }
      let value = [kSecValueData as String: buffer]
      // Do not delete a working credential when a replacement fails.
      var status = SecItemUpdate(query as CFDictionary, value as CFDictionary)
      if status == errSecItemNotFound {
        query[kSecValueData as String] = buffer
        query[kSecAttrLabel as String] = "Oyudent POS Messenger"
        status = SecItemAdd(query as CFDictionary, nil)
      }
      guard status == errSecSuccess else { return unavailable }
      return true
    case "remove":
      let status = SecItemDelete(query as CFDictionary)
      guard status == errSecSuccess || status == errSecItemNotFound else { return unavailable }
      return true
    default:
      return FlutterMethodNotImplemented
    }
  }
}
