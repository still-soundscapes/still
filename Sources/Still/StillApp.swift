import SwiftUI
#if os(macOS)
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
 var captureTimer: Timer?
 var frame = 0
 func applicationDidFinishLaunching(_ notification: Notification) {
  NSApplication.shared.setActivationPolicy(.regular)
  NSApplication.shared.activate(ignoringOtherApps:true)
  guard let index = CommandLine.arguments.firstIndex(of:"--screenshot") else { return }
  guard CommandLine.arguments.count > index+1,
        !CommandLine.arguments[index+1].isEmpty,
        !CommandLine.arguments[index+1].hasPrefix("--") else {
   fputs("Usage: Still --screenshot <file.png>\n", stderr)
   exit(2)
  }
  let destination = URL(fileURLWithPath:CommandLine.arguments[index+1])
  let deadline = Date().addingTimeInterval(30)
  captureTimer = Timer.scheduledTimer(withTimeInterval:1.0/60,repeats:true) { [weak self] timer in
   guard let self else { return }
   guard Date() < deadline else {
    fputs("Screenshot failed: no drawable window within 30 seconds.\n", stderr)
    exit(1)
   }
   guard let window = NSApplication.shared.windows.first(where:{$0.isVisible && $0.contentView != nil}),
         let view = window.contentView, view.bounds.width > 0, view.bounds.height > 0 else { return }
   view.layoutSubtreeIfNeeded()
   view.needsDisplay = true
   view.displayIfNeeded()
   self.frame += 1
   guard self.frame >= 120 else { return }
   guard let bitmap = view.bitmapImageRepForCachingDisplay(in:view.bounds) else { return }
   view.cacheDisplay(in:view.bounds,to:bitmap)
   guard let png = bitmap.representation(using:.png,properties:[:]) else { return }
   do {
    try FileManager.default.createDirectory(at:destination.deletingLastPathComponent(),withIntermediateDirectories:true)
    try png.write(to:destination,options:.atomic)
    timer.invalidate()
    print("Screenshot saved: \(destination.path)")
    NSApplication.shared.terminate(nil)
   } catch {
    fputs("Screenshot failed: \(error)\n", stderr)
    exit(1)
   }
  }
 }
 func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
#endif

@main struct StillApp: App {
 @ObservedObject private var model = AudioModel.shared
 #if os(macOS)
 @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate
 #endif
 var body: some Scene {
  WindowGroup {
   ContentView().environmentObject(model)
    #if os(macOS)
    .frame(minWidth:390,minHeight:640)
    #endif
  }
  #if os(macOS)
  .defaultSize(width:640,height:880)
  .windowStyle(.hiddenTitleBar)
  .commands { CommandGroup(replacing:.newItem) {} }
  #endif
 }
}
