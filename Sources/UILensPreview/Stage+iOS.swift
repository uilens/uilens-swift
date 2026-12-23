#if os(iOS)
import SwiftUI
import UIKit
import UILensCore
import UILensProtocol
import UILensRuntime

/// The interactive preview on iOS: the whole screen of the host app. The desktop cannot place it.
@MainActor
final class PreviewStage {
    static let capabilities: [Capability] = []

    let controller = UIHostingController(rootView: StageContent(instance: nil))
    var storyView: UIView { controller.view }

    init(title: String) {
        controller.view.backgroundColor = .clear
        controller.safeAreaRegions = []
        controller.sizingOptions = .intrinsicContentSize
    }

    var environment = StoryEnvironment() {
        didSet {
            controller.overrideUserInterfaceStyle = switch environment.appearance {
            case .system: .unspecified
            case .light: .light
            case .dark: .dark
            }
            controller.view.window?.overrideUserInterfaceStyle = controller.overrideUserInterfaceStyle
        }
    }

    func show(_ instance: StoryInstance?) {
        controller.rootView = StageContent(instance: instance)
        controller.view.invalidateIntrinsicContentSize()
    }

    var contentSize: CGSize { controller.sizeThatFits(in: CGSize(width: CGFloat.infinity, height: .infinity)) }
    var scale: Double { controller.traitCollection.displayScale }
    func place(_ placement: UILensProtocol.WindowPlacement) {}
    /// The host is the app in front of the simulator, so its story is always on screen.
    func beginMeasuring() async {}
    func endMeasuring() {}

    func commit() async {
        // The controller around the story gives it its frame, and does not learn of a new size by itself.
        controller.parent?.view.setNeedsLayout()
        controller.parent?.view.layoutIfNeeded()
        controller.view.layoutIfNeeded()
        CATransaction.flush()
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
    }

    func settle() async {
        for _ in 0..<3 {
            await commit()
            try? await Task.sleep(for: .milliseconds(16))
        }
    }

    func capture() throws(WireFailure) -> Data {
        let bounds = controller.view.bounds
        guard bounds.width >= 1, bounds.height >= 1 else { throw WireFailure(.storyFailed, "The story has no size, so there is nothing to capture") }
        guard bounds.width * scale <= 16384, bounds.height * scale <= 16384 else {
            throw WireFailure(.storyFailed, "A story of \(Int(bounds.width))×\(Int(bounds.height)) points is too large to capture")
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        return UIGraphicsImageRenderer(bounds: bounds, format: format).pngData { _ in controller.view.drawHierarchy(in: bounds, afterScreenUpdates: true) }
    }
}

struct PreviewScreen: UIViewControllerRepresentable {
    let host: PreviewHost
    func makeUIViewController(context: Context) -> CenteringController { CenteringController(content: host.stage.controller) }
    func updateUIViewController(_ controller: CenteringController, context: Context) {}
}

/// Keeps the story in the middle of the screen, or scrollable when it is larger.
final class CenteringController: UIViewController {
    private let content: UIViewController
    private let scroll = UIScrollView()
    init(content: UIViewController) {
        self.content = content
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("Made in code only") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        scroll.contentInsetAdjustmentBehavior = .always
        view.addSubview(scroll)
        addChild(content)
        scroll.addSubview(content.view)
        content.didMove(toParent: self)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        scroll.frame = view.bounds
        let size = (content as? UIHostingController<StageContent>)?.sizeThatFits(in: CGSize(width: CGFloat.infinity, height: .infinity)) ?? .zero
        let room = view.bounds.inset(by: scroll.adjustedContentInset).size
        scroll.contentSize = CGSize(width: max(size.width, room.width), height: max(size.height, room.height))
        content.view.frame = CGRect(x: ((scroll.contentSize.width - size.width) / 2).rounded(), y: ((scroll.contentSize.height - size.height) / 2).rounded(),
                                    width: size.width, height: size.height)
    }
}
#endif
