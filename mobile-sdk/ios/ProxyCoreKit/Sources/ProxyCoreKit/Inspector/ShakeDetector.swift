import Foundation
#if canImport(UIKit) && DEBUG
import SwiftUI
import UIKit

@MainActor
public final class ShakeDetector {
    public static let shared = ShakeDetector()
    private var installed = false
    private weak var activeInspectorController: UIViewController?

    private init() {}

    public func install() {
        guard !installed else { return }
        installed = true
        UIWindow.proxyCoreSwizzleShake()
    }

    public func presentInspector() {
        if activeInspectorController?.presentingViewController != nil {
            return
        }

        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }),
              let rootVC = (scene.windows.first(where: { $0.isKeyWindow })
                ?? scene.windows.first(where: { !$0.isHidden && $0.rootViewController != nil }))?.rootViewController else {
            return
        }

        var topVC = rootVC
        while let presented = topVC.presentedViewController {
            topVC = presented
        }

        if topVC is UIHostingController<InspectorSheetView>
            || topVC.isBeingPresented
            || topVC.isBeingDismissed {
            return
        }

        let host = UIHostingController(rootView: InspectorSheetView())
        host.modalPresentationStyle = .pageSheet
        if #available(iOS 15.0, *) {
            if let sheet = host.sheetPresentationController {
                sheet.prefersGrabberVisible = true
                sheet.detents = [.medium(), .large()]
            }
        }
        activeInspectorController = host
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        topVC.present(host, animated: true)
    }
}

private extension UIWindow {
    private typealias MotionEndedIMP = @convention(c) (AnyObject, Selector, Int, UIEvent?) -> Void
    private static var originalMotionEndedIMP: MotionEndedIMP?

    static func proxyCoreSwizzleShake() {
        let originalSelector = #selector(UIResponder.motionEnded(_:with:))
        let swizzledSelector = #selector(UIWindow.proxycore_motionEnded(_:with:))

        guard let originalMethod = class_getInstanceMethod(UIWindow.self, originalSelector),
              let swizzledMethod = class_getInstanceMethod(UIWindow.self, swizzledSelector) else {
            return
        }

        let originalIMP = method_getImplementation(originalMethod)
        originalMotionEndedIMP = unsafeBitCast(originalIMP, to: MotionEndedIMP.self)

        let swizzledIMP = method_getImplementation(swizzledMethod)
        let didAddMethod = class_addMethod(
            UIWindow.self,
            originalSelector,
            swizzledIMP,
            method_getTypeEncoding(swizzledMethod)
        )

        if !didAddMethod {
            method_setImplementation(originalMethod, swizzledIMP)
        }
    }

    @objc func proxycore_motionEnded(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {
        let originalSelector = #selector(UIResponder.motionEnded(_:with:))
        UIWindow.originalMotionEndedIMP?(self, originalSelector, motion.rawValue, event)
        if motion == .motionShake {
            Task { @MainActor in
                ShakeDetector.shared.presentInspector()
            }
        }
    }
}
#endif
