#if canImport(UIKit)
import UIKit
import SwiftUI

/// Hosts the shared chat web view. Present it yourself, or use `Cxone.presentChat(from:)` / `ChatView`.
public final class ChatViewController: UIViewController {
    /// Called when the visitor closes the chat. Default: dismiss this controller.
    public var onClose: (() -> Void)?

    private let container = UIView()
    private let spinner = UIActivityIndicatorView(style: .large)
    private let errorLabel = UILabel()
    private let retryButton = UIButton(type: .system)
    private let closeButton = UIButton(type: .close)
    private lazy var errorStack = UIStackView(arrangedSubviews: [errorLabel, retryButton])

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        view.accessibilityLabel = localized("chat.title")

        errorLabel.text = localized("chat.loadError")
        errorLabel.numberOfLines = 0
        errorLabel.textAlignment = .center
        errorLabel.font = .preferredFont(forTextStyle: .body)
        errorLabel.adjustsFontForContentSizeCategory = true
        retryButton.setTitle(localized("chat.retry"), for: .normal)
        retryButton.titleLabel?.font = .preferredFont(forTextStyle: .headline)
        retryButton.addAction(UIAction { _ in Cxone.session?.load() }, for: .primaryActionTriggered)
        closeButton.accessibilityLabel = localized("chat.close")
        closeButton.addAction(UIAction { [weak self] _ in self?.close() }, for: .primaryActionTriggered)

        errorStack.axis = .vertical
        errorStack.spacing = 16
        for v in [container, spinner, errorStack, closeButton] as [UIView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(v)
        }
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            container.topAnchor.constraint(equalTo: safe.topAnchor),
            container.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            container.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            container.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            spinner.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: safe.centerYAnchor),
            errorStack.centerYAnchor.constraint(equalTo: safe.centerYAnchor),
            errorStack.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 32),
            errorStack.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -32),
            closeButton.topAnchor.constraint(equalTo: safe.topAnchor, constant: 8),
            closeButton.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -16),
            closeButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 44),
            closeButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
        ])
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        Cxone.session?.attach(to: self, in: container)
        render()
    }

    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        Cxone.session?.bridge.setOpen(true)
    }

    public override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        Cxone.session?.bridge.setOpen(false)
        Cxone.session?.detach(from: self)
    }

    /// Native chrome shows only until the frame is ready (the frame has its own header and close button).
    func render() {
        guard isViewLoaded else { return }
        let session = Cxone.session
        let failed = session?.loadFailed ?? true
        let ready = session?.bridge.isReady ?? false
        container.isHidden = !ready
        errorStack.isHidden = !failed
        closeButton.isHidden = ready
        if !ready && !failed { spinner.startAnimating() } else { spinner.stopAnimating() }
    }

    func close() {
        if let onClose { onClose() } else { dismiss(animated: true) }
    }

    private func localized(_ key: String) -> String {
        NSLocalizedString(key, bundle: .module, comment: "")
    }
}

/// SwiftUI wrapper. Present it with `.fullScreenCover` (or `.sheet`) and close it in `onClose`.
public struct ChatView: UIViewControllerRepresentable {
    private let onClose: (() -> Void)?

    public init(onClose: (() -> Void)? = nil) {
        self.onClose = onClose
    }

    public func makeUIViewController(context: Context) -> ChatViewController {
        let controller = ChatViewController()
        controller.onClose = onClose
        return controller
    }

    public func updateUIViewController(_ controller: ChatViewController, context: Context) {
        controller.onClose = onClose
    }
}
#endif
