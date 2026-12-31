import SwiftUI
import UIKit

/// The feedback button that floats over every screen, sheets included, in a window of its own. Tapping it takes a picture
/// of the app as it is (never of the button) and opens it to draw on. Everything but the button lets touches through.
final class FeedbackOverlay {
    static let shared = FeedbackOverlay()

    private let center = FeedbackCenter.shared
    private var window: PassWindow?
    private let host = ButtonHost()

    /// Called when the app's screen is up; safe to call again.
    func start() {
        guard window == nil, let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        let window = PassWindow(windowScene: scene)
        window.windowLevel = .normal + 1
        window.rootViewController = host
        window.button = host.button
        host.button.addAction(UIAction { [weak self] _ in self?.tapped() }, for: .touchUpInside)
        self.window = window
        watch()
    }

    /// Follows the center: shown or not, the count of pictures, and the menu while a draft is open.
    private func watch() {
        withObservationTracking { update() } onChange: { [weak self] in Task { @MainActor in self?.watch() } }
    }
    private func update() {
        let shots = center.draft?.shots.count ?? 0, hasDraft = center.draft != nil
        let voice = VoiceNote.shared, isRecording = voice.isOn
        host.button.isHidden = !(center.showsButton || isRecording)
        host.setCount(shots)
        host.setRecording(isRecording, says: voice.phase == .starting ? "Getting ready…" : voice.words.isEmpty ? "Listening. Tap to stop." : voice.words)
        var items: [UIMenuElement] = []
        if shots < FeedbackDraft.maxShots {
            items.append(UIAction(title: "Mark Up This Screen", image: UIImage(systemName: "pencil.tip.crop.circle")) { [weak self] _ in self?.markUpScreen() })
        }
        items.append(UIAction(title: "Record Voice", image: UIImage(systemName: "mic")) { [weak self] _ in self?.record() })
        if hasDraft { items.append(UIAction(title: "Open Draft", image: UIImage(systemName: "square.and.pencil")) { [weak self] _ in self?.openDraft() }) }
        items.append(UIAction(title: "Hide This Button", image: UIImage(systemName: "eye.slash")) { [center] _ in center.buttonMode = .off; center.isCollecting = false })
        host.button.menu = isRecording ? nil : UIMenu(children: items)
        host.button.showsMenuAsPrimaryAction = hasDraft && !isRecording
        window?.isHidden = !(center.showsButton || isRecording || host.presentedViewController != nil)
    }

    // MARK: Presenting

    func openDraft() {
        center.begin()
        present(FeedbackComposer(center: center,
                                 markUp: { [weak self] in self?.close { self?.center.isCollecting = true } },
                                 edit: { [weak self] shot in self?.close { self?.edit(shot) } },
                                 close: { [weak self] in self?.close() })
            .environment(AppServices.storeCopy), fullScreen: false)
    }

    /// Where Kel is now, for an item started from Feedback itself.
    func rememberPlace() {
        let here = Self.place(in: scene)
        center.origin = here.name.isEmpty ? nil : (here.name, here.panel)
    }

    private func tapped() {
        guard VoiceNote.shared.isOn else { markUpScreen(); return }
        Task {
            await VoiceNote.shared.stop()
            if center.draft != nil { openDraft() }
        }
    }
    /// Listens while Kel moves around the app; a tap on the button stops it and opens the draft.
    private func record() {
        if center.draft == nil { rememberPlace() }
        VoiceNote.shared.start()
        whenRecordingFails()
    }
    private func whenRecordingFails() {
        withObservationTracking { _ = VoiceNote.shared.problem } onChange: { [weak self] in
            Task { @MainActor in
                guard let self, VoiceNote.shared.problem != nil, self.host.presentedViewController == nil else { return }
                self.openDraft()   // the draft says what went wrong, and can be typed in
            }
        }
    }

    private func markUpScreen() {
        guard host.presentedViewController == nil, let picture = Self.picture(of: scene) else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let here = Self.place(in: scene)
        markUp(picture) { [center] jpeg in center.add(FeedbackShot(jpeg: jpeg, place: here.name), panel: here.panel) }
    }
    /// Draws more on a picture already in the draft.
    private func edit(_ shot: FeedbackShot) {
        guard let picture = UIImage(data: shot.jpeg) else { return }
        markUp(picture) { [center] jpeg in
            if let i = center.draft?.shots.firstIndex(where: { $0.id == shot.id }) { center.draft?.shots[i].jpeg = jpeg }
        }
    }
    private func markUp(_ picture: UIImage, keep: @escaping (Data) -> Void) {
        let again = center.draft != nil
        present(MarkupEditor(image: picture) { [weak self] marked in
            Task { await VoiceNote.shared.stop() }
            if let jpeg = FeedbackShot.jpeg(marked) { keep(jpeg) }
            self?.close { self?.openDraft() }
        } cancel: { [weak self] in
            Task { await VoiceNote.shared.stop() }
            self?.close { if again { self?.openDraft() } }
        }, fullScreen: true)
    }

    private func present(_ view: some View, fullScreen: Bool) {
        start()
        guard let window, host.presentedViewController == nil else { return }
        let page = Page(rootView: AnyView(view))
        page.modalPresentationStyle = fullScreen ? .fullScreen : .pageSheet
        page.gone = { [weak self] in
            guard let self, self.host.presentedViewController == nil else { return }
            Self.appWindows(self.scene).last?.makeKey()
            self.update()
        }
        window.isHidden = false
        window.makeKey()   // so the keyboard comes to this window
        host.present(page, animated: true)
    }
    private func close(_ then: @escaping () -> Void = {}) { host.dismiss(animated: true, completion: then) }

    // MARK: The screen

    private var scene: UIWindowScene? { window?.windowScene }
    private static func appWindows(_ scene: UIWindowScene?) -> [UIWindow] {
        (scene?.windows ?? []).filter { !($0 is PassWindow) && !$0.isHidden && $0.windowLevel == .normal }
    }
    private static func picture(of scene: UIWindowScene?) -> UIImage? {
        let windows = appWindows(scene)
        guard let bounds = windows.last?.bounds, bounds.width > 0 else { return nil }
        return UIGraphicsImageRenderer(bounds: bounds).image { _ in
            for window in windows { window.drawHierarchy(in: window.bounds, afterScreenUpdates: false) }
        }
    }

    /// The tab and the page's title ("Body › Recipes"), and Engage web's panel for it.
    private static func place(in scene: UIWindowScene?) -> (name: String, panel: String?) {
        var tab: String?, title: String?
        func visit(_ page: UIViewController) {
            if let tabs = page as? UITabBarController, let chosen = tabs.selectedViewController {
                tab = chosen.tabBarItem.title ?? tabs.tabBar.selectedItem?.title
                visit(chosen)
            } else if let stack = page as? UINavigationController, let top = stack.topViewController {
                if let t = top.navigationItem.title ?? top.title, !t.isEmpty { title = t }
                visit(top)
            } else {
                for child in page.children where child.viewIfLoaded?.window != nil { visit(child) }
            }
            if let over = page.presentedViewController, !over.isBeingDismissed, over.presentingViewController === page || page.parent == nil { visit(over) }
        }
        if let root = appWindows(scene).last?.rootViewController { visit(root) }
        let panel = ["Today": "actions", "Actions": "actions", "Mind": "mind", "Body": "health", "Soul": "soul"][tab ?? ""]
        let parts = [tab, title == tab ? nil : title].compactMap { $0 }
        return (String(parts.joined(separator: " › ").prefix(60)), panel)
    }

    private final class PassWindow: UIWindow {
        weak var button: UIView?
        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            if rootViewController?.presentedViewController != nil { return super.hitTest(point, with: event) }
            guard let button, !button.isHidden, button.frame.insetBy(dx: -6, dy: -6).contains(convert(point, to: button.superview)) else { return nil }
            return button
        }
    }
    private final class Page: UIHostingController<AnyView> {
        var gone: () -> Void = {}
        override func viewDidDisappear(_ animated: Bool) { super.viewDidDisappear(animated); gone() }
    }

    /// The round button; drag it out of the way and it stays there.
    private final class ButtonHost: UIViewController {
        let button = UIButton(type: .system)
        private let count = UILabel()
        /// What's being heard, beside the button.
        private let caption = CaptionLabel()
        private static let size = 52.0
        /// The middle, as fractions of the safe area.
        private var spot: CGPoint {
            get {
                let d = UserDefaults.standard
                return d.object(forKey: "feedbackButtonX") == nil ? CGPoint(x: 1, y: 0.7) : CGPoint(x: d.double(forKey: "feedbackButtonX"), y: d.double(forKey: "feedbackButtonY"))
            }
            set { UserDefaults.standard.set(newValue.x, forKey: "feedbackButtonX"); UserDefaults.standard.set(newValue.y, forKey: "feedbackButtonY") }
        }

        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .clear
            var look = UIButton.Configuration.filled()
            look.image = UIImage(systemName: "pencil.and.scribble")
            look.preferredSymbolConfigurationForImage = .init(pointSize: 20, weight: .semibold)
            look.cornerStyle = .capsule
            look.baseBackgroundColor = .systemOrange
            look.baseForegroundColor = .black
            button.configuration = look
            button.accessibilityLabel = "Mark up this screen for feedback"
            button.layer.shadowOpacity = 0.25
            button.layer.shadowRadius = 6
            button.layer.shadowOffset = CGSize(width: 0, height: 2)
            button.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(panned)))
            view.addSubview(button)
            count.font = .systemFont(ofSize: 13, weight: .bold)
            count.textAlignment = .center
            count.textColor = .white
            count.backgroundColor = .systemRed
            count.layer.cornerRadius = 10
            count.clipsToBounds = true
            count.isAccessibilityElement = false
            count.isUserInteractionEnabled = false
            button.addSubview(count)
            caption.font = .preferredFont(forTextStyle: .footnote)
            caption.textColor = .white
            caption.backgroundColor = UIColor.black.withAlphaComponent(0.8)
            caption.numberOfLines = 3
            caption.lineBreakMode = .byTruncatingHead   // the latest words
            caption.layer.cornerRadius = 10
            caption.clipsToBounds = true
            caption.isHidden = true
            caption.isUserInteractionEnabled = false
            view.addSubview(caption)
            // The keyboard is in front of every window, so the button moves up out of its way.
            NotificationCenter.default.addObserver(self, selector: #selector(keyboardMoved), name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        }
        private var keyboardTop = Double.infinity
        @objc private func keyboardMoved(_ note: Notification) {
            guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
            let top = view.convert(frame, from: nil).minY
            keyboardTop = top < view.bounds.height ? top : .infinity
            UIView.animate(withDuration: 0.25) { self.place() }
        }
        private func place() {
            let y = room.minY + spot.y * room.height
            button.center = CGPoint(x: room.minX + spot.x * room.width, y: max(room.minY, min(y, keyboardTop - Self.size / 2 - 12)))
            placeCaption()
        }
        private func placeCaption() {
            guard !caption.isHidden else { return }
            let need = caption.sizeThatFits(CGSize(width: min(260, view.bounds.width - Self.size - 48), height: 200))
            let onRight = button.center.x > view.bounds.midX
            caption.frame = CGRect(x: onRight ? button.frame.minX - need.width - 10 : button.frame.maxX + 10, y: button.center.y - need.height / 2, width: need.width, height: need.height)
        }
        private var isRecording = false
        func setRecording(_ on: Bool, says: String) {
            loadViewIfNeeded()
            caption.isHidden = !on
            caption.text = says
            placeCaption()
            guard on != isRecording else { return }
            isRecording = on
            button.configuration?.image = UIImage(systemName: on ? "stop.fill" : "pencil.and.scribble")
            button.configuration?.baseBackgroundColor = on ? .systemRed : .systemOrange
            button.configuration?.baseForegroundColor = on ? .white : .black
            button.accessibilityLabel = on ? "Stop recording" : "Mark up this screen for feedback"
        }
        func setCount(_ n: Int) {
            loadViewIfNeeded()
            count.isHidden = n == 0
            count.text = "\(n)"
            button.accessibilityValue = n == 0 ? nil : n == 1 ? "1 picture in the draft" : "\(n) pictures in the draft"
        }
        private var room: CGRect { view.bounds.inset(by: view.safeAreaInsets).insetBy(dx: Self.size / 2 + 8, dy: Self.size / 2 + 8) }
        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            button.bounds.size = CGSize(width: Self.size, height: Self.size)
            count.frame = CGRect(x: Self.size - 16, y: -4, width: 20, height: 20)
            place()
        }
        @objc private func panned(_ pan: UIPanGestureRecognizer) {
            let step = pan.translation(in: view)
            pan.setTranslation(.zero, in: view)
            button.center = CGPoint(x: min(max(button.center.x + step.x, room.minX), room.maxX), y: min(max(button.center.y + step.y, room.minY), room.maxY))
            placeCaption()
            guard pan.state == .ended || pan.state == .cancelled, room.width > 0, room.height > 0 else { return }
            // Settles on the nearer side.
            spot = CGPoint(x: button.center.x < room.midX ? 0 : 1, y: (button.center.y - room.minY) / room.height)
            UIView.animate(withDuration: 0.25) { self.button.center.x = self.spot.x == 0 ? self.room.minX : self.room.maxX; self.placeCaption() }
        }
    }

    private final class CaptionLabel: UILabel {
        private let inset = UIEdgeInsets(top: 7, left: 10, bottom: 7, right: 10)
        override func drawText(in rect: CGRect) { super.drawText(in: rect.inset(by: inset)) }
        override func sizeThatFits(_ size: CGSize) -> CGSize {
            let fit = super.sizeThatFits(CGSize(width: size.width - inset.left - inset.right, height: size.height))
            return CGSize(width: ceil(fit.width) + inset.left + inset.right, height: ceil(fit.height) + inset.top + inset.bottom)
        }
    }
}
