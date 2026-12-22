import AppKit
import SipMomentKit

@MainActor
func bootstrap() {
    SipMomentBootstrap.run()
}

// 使用 NSApplicationMain 启动，确保在主线程调用 @MainActor 方法
let app = NSApplication.shared
app.setActivationPolicy(.regular)
app.finishLaunching()

// 在主线程异步调用 bootstrap
DispatchQueue.main.async {
    Task { @MainActor in
        bootstrap()
    }
}

app.run()
