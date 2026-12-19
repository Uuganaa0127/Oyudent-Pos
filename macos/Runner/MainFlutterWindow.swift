import Cocoa
import PDFKit
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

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
