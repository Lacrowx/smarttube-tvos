import AVKit
import SmartTubeCore
import SwiftUI

private let nativeLog = AppLogger(category: "NativePlayer")

// MARK: - Pages and panels over the player

extension TVNativePlayerView.Coordinator {
    /// The video card's playlist picker, presented over the player (a SwiftUI sheet can't be:
    /// the player is UIKit's). Its blur keeps the video showing behind the list.
    func presentPlaylistPicker() {
        guard let api = vm?.api, let video else { return }
        let page = PlayerHostingController<PlaylistPickerSheet>(services: services)
        page.page = PlaylistPickerSheet(
            mode: .save, video: video, sourcePlaylistId: nil, api: api,
            onFinished: { [weak self] in self?.show($0) },
            close: { [weak page] in
                // Only this page: dismiss on a controller that isn't presented would close the player.
                guard let page, page.presentingViewController != nil else { return }
                page.dismiss(animated: true)
            })
        page.modalPresentationStyle = .blurOverFullScreen
        presentOverPlayer(page)
    }

    /// The phone page's QR code, large enough to scan from the couch, above the button that
    /// opened it.
    func presentPhoneCode() {
        let page = PlayerHostingController<PhoneCodePopover>(services: services)
        page.page = PhoneCodePopover(anchor: overlayModel.focusedControl?.frame) { [weak page] in
            // Only this page: dismiss on a controller that isn't presented would close the player.
            guard let page, page.presentingViewController != nil else { return }
            page.dismiss(animated: true)
        }
        // Over the video, which keeps playing around the panel.
        page.modalPresentationStyle = .overFullScreen
        page.modalTransitionStyle = .crossDissolve
        presentOverPlayer(page)
    }

    /// The result of a Watch Later or playlist action, in a toast over the video.
    func show(_ outcome: PlaylistActions.Outcome) {
        overlayModel.notice = outcome.notice
    }

    /// Presents `page` from the player once nothing else is: AVKit's info panel (or a closing
    /// menu) is a presented controller, and a controller presents one at a time. `presented`
    /// runs once `page` shows.
    private func presentOverPlayer(_ page: UIViewController, presented shown: (() -> Void)? = nil) {
        guard let controller else { return }
        guard let presented = controller.presentedViewController else {
            controller.present(page, animated: true, completion: shown)
            return
        }
        nativeLog.notice("[native] closes \(String(describing: type(of: presented))) to present")
        if presented.isBeingDismissed, let coordinator = presented.transitionCoordinator {
            coordinator.animate(alongsideTransition: nil) { [weak controller] _ in
                controller?.present(page, animated: true, completion: shown)
            }
        } else {
            presented.dismiss(animated: false) { [weak controller] in
                controller?.present(page, animated: true, completion: shown)
            }
        }
    }

    // MARK: Info panel

    func infoControllers(for state: TVNativePlayerState, vm: PlaybackViewModel) -> [UIViewController] {
        var controllers: [UIViewController] = []
        let related = PlayerHostingController(services: services, page: TVNativeRelatedView(vm: vm))
        related.title = String(localized: "Related")
        controllers.append(related)
        let description = PlayerHostingController(
            services: services, page: TVNativeDescriptionView(text: state.description, vm: vm))
        description.title = String(localized: "Description")
        controllers.append(description)
        for controller in controllers {
            controller.preferredContentSize = CGSize(width: 1920, height: TVNativeInfoPanel.height)
        }
        return controllers
    }

    /// Comments from the transport bar's Comments button: a floating glass panel on the right,
    /// beside the playing video. Stays until Back or `TVCommentsPage.idleTimeout`.
    func presentComments(startingAt comment: Comment?) {
        guard let controller, let vm, let videoId = vm.currentVideo?.id else { return }
        // Never a second comments page.
        var top: UIViewController = controller
        while let next = top.presentedViewController { top = next }
        guard !(top is TVCommentsPanelController) else { return }
        let page = TVCommentsPanelController(services: services)
        page.page = TVCommentsPage(
            comments: vm.comments, videoId: videoId, startingAt: comment
        ) { [weak page] in
            // Only this page: dismiss on a controller that isn't presented would close the player.
            guard let page, page.presentingViewController != nil else { return }
            page.dismiss(animated: true)
        }
        // However the panel goes: its Back, the idle timeout, UIKit's own dismissal while
        // nothing in it has focus, or another page taking its place.
        page.onDisappear = { [weak controller] in
            controller?.playbackControlsIncludeInfoViews = true
            controller?.showsPlaybackControls = true
        }
        // Over the video, which keeps playing beside the panel. Fades in: the panel isn't
        // a sheet coming up from the bottom.
        page.modalPresentationStyle = .overFullScreen
        page.modalTransitionStyle = .crossDissolve
        // AVKit's controls and info views stay hidden while the panel is open; hidden once it
        // shows, so a presentation UIKit drops leaves them alone.
        presentOverPlayer(page) { [weak controller] in
            controller?.playbackControlsIncludeInfoViews = false
            controller?.showsPlaybackControls = false
        }
    }
}

/// The comments panel's controller, which reports its disappearance.
private final class TVCommentsPanelController: PlayerHostingController<TVCommentsPage> {
    var onDisappear: (() -> Void)?

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        onDisappear?()
    }
}
