import AVKit
import SwiftUI

@MainActor
final class OrientationPolicy: NSObject, UIApplicationDelegate {
    static weak var landscapeWindow: UIWindow?

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        if let locked = Self.landscapeWindow, window == nil || window === locked { return .landscape }
        return UIDevice.current.userInterfaceIdiom == .pad ? .all : .allButUpsideDown
    }
}

/// Presents AVKit itself so its close button, scrubber, tracks and accessibility controls remain native.
struct SystemFullscreen: UIViewControllerRepresentable {
    let player: AVPlayer
    @Binding var isPresented: Bool

    func makeUIViewController(context: Context) -> Presenter { Presenter() }
    func updateUIViewController(_ host: Presenter, context: Context) {
        host.didClose = { isPresented = false }
        if isPresented { host.show(player) } else { host.close() }
    }
    static func dismantleUIViewController(_ host: Presenter, coordinator: ()) {
        host.didClose = nil
        host.close()
    }

    final class Presenter: UIViewController, AVPlayerViewControllerDelegate, UIAdaptivePresentationControllerDelegate {
        var didClose: (() -> Void)?
        private var movie: AVPlayerViewController?
        private weak var window: UIWindow?
        private var previousOrientation: UIInterfaceOrientationMask = .portrait

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            if let movie, movie.presentingViewController == nil, !movie.isBeingPresented {
                finish(movie)
            }
        }

        func show(_ player: AVPlayer) {
            guard movie == nil, let window = viewIfLoaded?.window, let scene = window.windowScene else { return }
            self.window = window
            switch scene.effectiveGeometry.interfaceOrientation {
            case .landscapeRight: previousOrientation = .landscapeRight
            case .landscapeLeft: previousOrientation = .landscapeLeft
            case .portraitUpsideDown: previousOrientation = .portraitUpsideDown
            default: previousOrientation = .portrait
            }
            let controller = AVPlayerViewController()
            controller.player = player
            controller.showsPlaybackControls = true
            controller.modalPresentationStyle = .fullScreen
            controller.delegate = self
            movie = controller
            OrientationPolicy.landscapeWindow = window
            controller.setNeedsUpdateOfSupportedInterfaceOrientations()
            present(controller, animated: true) { [weak self, weak controller] in
                guard let self, let controller, self.movie === controller else { return }
                controller.presentationController?.delegate = self
                controller.setNeedsUpdateOfSupportedInterfaceOrientations()
                scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscape))
            }
        }

        func close() {
            guard let movie, !movie.isBeingDismissed else { return }
            movie.dismiss(animated: true) { [weak self] in self?.finish(movie) }
        }

        func playerViewController(_ playerViewController: AVPlayerViewController,
                                  willEndFullScreenPresentationWithAnimationCoordinator coordinator: UIViewControllerTransitionCoordinator) {
            let wasPlaying = playerViewController.player?.timeControlStatus != .paused
            coordinator.animate(alongsideTransition: nil) { [weak self] context in
                guard let self, !context.isCancelled else { return }
                let player = playerViewController.player
                self.finish(playerViewController)
                if wasPlaying { player?.play() }
            }
        }

        func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
            if let movie, movie === presentationController.presentedViewController { finish(movie) }
        }

        private func finish(_ controller: AVPlayerViewController) {
            guard movie === controller else { return }
            movie = nil
            controller.player = nil
            if let window, OrientationPolicy.landscapeWindow === window {
                OrientationPolicy.landscapeWindow = nil
                window.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
                var visible = window.rootViewController
                while let next = visible?.presentedViewController { visible = next }
                visible?.setNeedsUpdateOfSupportedInterfaceOrientations()
                window.windowScene?.requestGeometryUpdate(.iOS(interfaceOrientations: previousOrientation))
            }
            didClose?()
        }
    }
}
