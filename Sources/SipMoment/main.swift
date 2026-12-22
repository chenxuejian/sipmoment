import AppKit
import SipMomentKit

// 直接走 Bootstrap：内部会创建 AppDelegate、设置 activation policy 并运行事件循环。
// main.swift 顶层代码运行在主线程，用 assumeIsolated 满足 @MainActor 隔离要求。
// 注意：不要在这里再次调用 NSApplication.shared.run()，否则会与 Bootstrap 内部的
// app.run() 形成嵌套运行循环，导致 delegate 永远不初始化。
MainActor.assumeIsolated {
    SipMomentBootstrap.run()
}