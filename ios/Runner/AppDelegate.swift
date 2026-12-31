import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    // 与 Android 同名的 cn.moetune.music/screen 通道：
    // 横屏常亮、更新弹窗打开仓库页/分享 ipa 都走这里。
    // 之前 iOS 没注册该通道，更新弹窗「去仓库下载」点了直接抛 MissingPluginException，毫无反应。
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "MoeTuneScreenChannel") {
      let channel = FlutterMethodChannel(
        name: "cn.moetune.music/screen",
        binaryMessenger: registrar.messenger()
      )
      channel.setMethodCallHandler { [weak self] call, result in
        switch call.method {
        case "keepAwake":
          let on = (call.arguments as? Bool) ?? false
          DispatchQueue.main.async {
            UIApplication.shared.isIdleTimerDisabled = on
          }
          result(nil)
        case "openUrl":
          guard let str = call.arguments as? String, let url = URL(string: str) else {
            result(FlutterError(code: "bad_args", message: "url is null", details: nil))
            return
          }
          DispatchQueue.main.async {
            UIApplication.shared.open(url, options: [:]) { ok in
              if ok {
                result(true)
              } else {
                result(FlutterError(code: "open_failed", message: "系统打不开该链接", details: str))
              }
            }
          }
        case "shareFile":
          guard let path = call.arguments as? String else {
            result(FlutterError(code: "bad_args", message: "path is null", details: nil))
            return
          }
          DispatchQueue.main.async {
            self?.presentShare(path: path, result: result)
          }
        default:
          result(FlutterMethodNotImplemented)
        }
      }
    }
  }

  /// 把下载好的 ipa 交给系统分享面板：存到「文件」、AirDrop、发给重签工具。
  private func presentShare(path: String, result: @escaping FlutterResult) {
    guard FileManager.default.fileExists(atPath: path) else {
      result(FlutterError(code: "not_found", message: "文件不存在", details: path))
      return
    }
    guard let top = topViewController() else {
      result(FlutterError(code: "no_vc", message: "找不到可展示的界面", details: nil))
      return
    }
    let vc = UIActivityViewController(activityItems: [URL(fileURLWithPath: path)], applicationActivities: nil)
    if let pop = vc.popoverPresentationController {
      pop.sourceView = top.view
      pop.sourceRect = CGRect(
        x: top.view.bounds.midX,
        y: top.view.bounds.midY,
        width: 0,
        height: 0
      )
      pop.permittedArrowDirections = []
    }
    top.present(vc, animated: true) { result(true) }
  }

  private func topViewController() -> UIViewController? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    var top = scenes
      .flatMap { $0.windows }
      .first(where: { $0.isKeyWindow })?
      .rootViewController
    while let presented = top?.presentedViewController {
      top = presented
    }
    return top
  }
}
