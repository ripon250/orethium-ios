import UIKit
import WebKit
import Security
import LocalAuthentication

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    private let controller = WalletController()

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        let main = UIWindow(frame: UIScreen.main.bounds)
        main.rootViewController = controller
        main.makeKeyAndVisible()
        window = main
        return true
    }

    func applicationWillResignActive(_ application: UIApplication) {
        controller.hideWallet()
    }

    func applicationDidBecomeActive(_ application: UIApplication) {
        controller.revealWallet()
    }

    func applicationDidEnterBackground(_ application: UIApplication) {
        controller.resetAuthentication()
    }

    func applicationProtectedDataWillBecomeUnavailable(_ application: UIApplication) {
        controller.resetAuthentication()
    }

    func applicationProtectedDataDidBecomeAvailable(_ application: UIApplication) {
        controller.revealWallet()
    }
}

final class WalletController: UIViewController, WKNavigationDelegate {
    private var web: WKWebView!
    private let privacy = UIView()
    private let unlock = UIButton(type: .system)
    private var challenge: LAContext?
    private var hasAccess = false
    private let bridge = WalletBridge()
    private var index: URL?

    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 0.047, green: 0.047, blue: 0.098, alpha: 1)
        bridge.controller = self
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.userContentController.addScriptMessageHandler(bridge, contentWorld: .page, name: "oth")
        web = WKWebView(frame: .zero, configuration: config)
        web.isHidden = true
        web.navigationDelegate = self
        web.isOpaque = false
        web.backgroundColor = view.backgroundColor
        web.scrollView.backgroundColor = view.backgroundColor
        web.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(web)
        NSLayoutConstraint.activate([
            web.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            web.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            web.topAnchor.constraint(equalTo: view.topAnchor),
            web.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        privacy.backgroundColor = view.backgroundColor
        privacy.frame = view.bounds
        privacy.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        privacy.isHidden = false
        unlock.setTitle("UNLOCK ORETHIUM", for: .normal)
        unlock.setTitleColor(.black, for: .normal)
        unlock.titleLabel?.font = .monospacedSystemFont(ofSize: 15, weight: .medium)
        unlock.backgroundColor = UIColor(red: 1, green: 0.8, blue: 0.42, alpha: 1)
        unlock.layer.cornerRadius = 14
        unlock.translatesAutoresizingMaskIntoConstraints = false
        unlock.addTarget(self, action: #selector(authenticate), for: .touchUpInside)
        privacy.addSubview(unlock)
        NSLayoutConstraint.activate([
            unlock.centerXAnchor.constraint(equalTo: privacy.centerXAnchor),
            unlock.centerYAnchor.constraint(equalTo: privacy.centerYAnchor),
            unlock.heightAnchor.constraint(equalToConstant: 54),
            unlock.widthAnchor.constraint(equalToConstant: 225)
        ])
        view.addSubview(privacy)
        if #available(iOS 17.0, *) {
            registerForTraitChanges([UITraitSceneCaptureState.self]) { (owner: WalletController, _: UITraitCollection) in
                owner.captureChanged()
            }
        } else {
            NotificationCenter.default.addObserver(self, selector: #selector(captureChanged),
                name: UIScreen.capturedDidChangeNotification, object: nil)
        }
        guard let url = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "ui") else {
            assertionFailure("The local wallet UI folder is missing from Copy Bundle Resources")
            return
        }
        index = url
        web.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let url = action.request.url
        let local = url?.isFileURL == true && url?.standardizedFileURL == index?.standardizedFileURL
        decisionHandler(local && action.targetFrame?.isMainFrame == true ? .allow : .cancel)
    }

    private var captureActive: Bool {
        if #available(iOS 17.0, *) {
            return traitCollection.sceneCaptureState == .active
        }
        return (viewIfLoaded?.window?.screen ?? UIScreen.main).isCaptured
    }

    @objc private func captureChanged() {
        if captureActive { resetAuthentication() }
        revealWallet()
    }

    var visibleToOwner: Bool {
        return hasAccess && isViewLoaded && !web.isHidden && !captureActive &&
            UIApplication.shared.isProtectedDataAvailable && UIApplication.shared.applicationState == .active
    }

    func hideWallet() {
        bridge.cancel()
        guard isViewLoaded else { return }
        privacy.isHidden = false
        web.isHidden = true
        web.endEditing(true)
        web.evaluateJavaScript("window.othLock && window.othLock()", completionHandler: nil)
    }
    func revealWallet() {
        guard isViewLoaded else { return }
        if captureActive || !UIApplication.shared.isProtectedDataAvailable {
            resetAuthentication()
            unlock.setTitle(captureActive ? "STOP SCREEN SHARING" : "UNLOCK THIS DEVICE", for: .normal)
            unlock.isEnabled = false
            return
        }
        unlock.setTitle("UNLOCK ORETHIUM", for: .normal)
        unlock.isEnabled = challenge == nil
        guard UIApplication.shared.applicationState == .active else { return }
        privacy.isHidden = hasAccess
        web.isHidden = !hasAccess
    }
    func resetAuthentication() {
        hasAccess = false
        challenge?.invalidate()
        challenge = nil
        unlock.isEnabled = true
        hideWallet()
    }
    @objc private func authenticate() {
        guard challenge == nil, !hasAccess, !captureActive, UIApplication.shared.isProtectedDataAvailable,
              UIApplication.shared.applicationState == .active else { return }
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            unlock.setTitle("SET A DEVICE PASSCODE", for: .normal)
            return
        }
        unlock.isEnabled = false
        challenge = context
        context.evaluatePolicy(.deviceOwnerAuthentication,
            localizedReason: "Open your local Orethium wallet") { [weak self] authorized, _ in
            DispatchQueue.main.async {
                guard let self = self, self.challenge === context else { return }
                self.challenge = nil
                self.unlock.isEnabled = true
                self.hasAccess = authorized && !self.captureActive && UIApplication.shared.isProtectedDataAvailable &&
                    UIApplication.shared.applicationState != .background
                if UIApplication.shared.applicationState == .active { self.revealWallet() }
            }
        }
    }
}

// Only the review text and the resulting signed JSON are public. The native
// password field is unrelated to the HTML controls used for account setup.
private final class TransferSheet: UIViewController {
    weak var wallet: WalletController?
    let password = UITextField()
    private let details = UITextView()
    private let sign = UIButton(type: .system)
    private let cancel = UIButton(type: .system)
    private var approved: [UInt8]
    private var completion: ((String) -> Void)?

    init(payload: [UInt8], review: [UInt8], reply: @escaping (String) -> Void) {
        self.approved = Array(review.prefix(64)) + payload
        self.completion = reply
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .overFullScreen
        details.text = String(decoding: review.dropFirst(64), as: UTF8.self)
    }
    required init?(coder: NSCoder) { return nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .dark
        view.backgroundColor = UIColor(red:0.05, green:0.07, blue:0.14, alpha:1)
        let heading = UILabel()
        heading.font = .monospacedSystemFont(ofSize:16, weight:.medium)
        heading.text = "RUST   /   HYBRID 04"
        heading.textColor = .systemMint
        details.isEditable = false
        details.isSelectable = false
        details.backgroundColor = .clear
        details.font = .monospacedSystemFont(ofSize:14, weight:.regular)
        details.textColor = .white
        details.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        password.isSecureTextEntry = true
        password.placeholder = "Wallet password"
        password.borderStyle = .roundedRect
        password.autocorrectionType = .no
        password.autocapitalizationType = .none
        password.smartQuotesType = .no
        password.smartDashesType = .no
        sign.setTitle("SIGN REQUEST", for: .normal)
        sign.backgroundColor = .systemYellow
        sign.setTitleColor(.black, for: .normal)
        sign.layer.cornerRadius = 10
        sign.addTarget(self, action:#selector(approve), for:.touchUpInside)
        cancel.setTitle("CANCEL", for:.normal)
        cancel.addTarget(self, action:#selector(reject), for:.touchUpInside)
        let row = UIStackView(arrangedSubviews:[cancel,sign])
        row.spacing = 10
        row.distribution = .fillEqually
        let stack = UIStackView(arrangedSubviews:[heading, details, password, row])
        stack.axis = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo:safe.leadingAnchor,constant:18),
            stack.trailingAnchor.constraint(equalTo:safe.trailingAnchor,constant:-18),
            stack.topAnchor.constraint(equalTo:safe.topAnchor,constant:12),
            stack.bottomAnchor.constraint(equalTo:view.keyboardLayoutGuide.topAnchor,constant:-12),
            password.heightAnchor.constraint(equalToConstant:44),
            row.heightAnchor.constraint(equalToConstant:46)
        ])
    }

    @objc func reject() { finish("") }

    private func finish(_ result: String) {
        guard let reply = completion else { return }
        completion = nil
        password.text = nil
        dismiss(animated:false)
        reply(result)
    }

    private final class Work {
        var pass: [UInt8]
        let input: [UInt8]
        @MainActor init(_ field: UITextField, _ data: [UInt8]) {
            pass = Array((field.text ?? "").utf8)
            field.text = nil
            input = data
        }
        func perform() -> String {
            guard let result = try? OthWallet.handoff(password: &pass, input:input) else { return "" }
            return String(decoding:result,as:UTF8.self)
        }
    }

    @objc private func approve() {
        guard completion != nil, sign.isEnabled, wallet?.visibleToOwner == true,
              let count = password.text?.utf8.count, (1...1024).contains(count) else { return }
        sign.isEnabled = false
        password.isEnabled = false
        let job = Work(password,approved)
        let worker = Thread { [weak self] in
            let result = job.perform()
            DispatchQueue.main.async { [weak self] in
                self?.finish(self?.wallet?.visibleToOwner == true ? result : "")
            }
        }
        worker.stackSize = 4 * 1024 * 1024
        worker.start()
    }
}

@MainActor final class WalletBridge: NSObject, WKScriptMessageHandlerWithReply {
    weak var controller: WalletController?
    private var sheet: TransferSheet?
    func cancel() { sheet?.reject() }
    private func canonical(_ value: String?, bytes: Int) -> Bool {
        guard let encoded = value, let data = Data(base64Encoded: encoded) else { return false }
        return data.count == bytes && data.base64EncodedString() == encoded
    }
    private var lookup: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: Bundle.main.bundleIdentifier ?? "dev.orethium.localwallet",
         kSecAttrAccount as String: "encrypted-oth-v1",
         kSecAttrSynchronizable as String: false]
    }

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        guard message.frameInfo.isMainFrame, message.frameInfo.request.url?.isFileURL == true,
              let fields = message.body as? [String: String],
              let command = fields["op"] else {
            replyHandler(nil, "Local wallet only")
            return
        }
        var query = lookup
        switch command {
        case "cancelTransfer":
            cancel()
            replyHandler(true, nil)
        case "reviewTransfer":
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            var stored: CFTypeRef?
            guard fields.count == 2, let owner = controller, owner.visibleToOwner,
                  owner.presentedViewController == nil, sheet == nil,
                  let order = fields["text"], order.utf8.count <= 8192,
                  SecItemCopyMatching(query as CFDictionary, &stored) == errSecSuccess,
                  let backup = stored as? Data, backup.count <= 512 else {
                replyHandler(nil, "Unlock the device and review a fresh request")
                return
            }
            var payload = [UInt8]("[".utf8)
            payload.append(contentsOf: backup)
            payload.append(contentsOf: ",".utf8)
            payload.append(contentsOf: order.utf8)
            payload.append(contentsOf: "]".utf8)
            var empty: [UInt8] = []
            guard let review = try? OthWallet.handoff(password:&empty, input:payload) else {
                replyHandler(nil, "Device rejected transfer")
                return
            }
            let prompt = TransferSheet(payload:payload, review:review) { [weak self] signed in
                self?.sheet = nil
                replyHandler(signed, nil)
            }
            prompt.wallet = owner
            sheet = prompt
            owner.present(prompt, animated:false)
        case "load":
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            var value: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &value)
            if status == errSecItemNotFound {
                replyHandler("", nil)
            } else if status == errSecSuccess, let data = value as? Data,
                      let text = String(data: data, encoding: .utf8) {
                replyHandler(text, nil)
            } else { replyHandler(nil, "Unlock the device to open your vault") }
        case "save":
            let sealedLengths = ["OTH-LOCAL-2-4": 120, "OTH-LOCAL-2-3": 96, "OTH-LOCAL-1": 48]
            guard controller?.visibleToOwner == true, let text = fields["text"], text.utf8.count <= 512,
                  let data = text.data(using: .utf8),
                  let item = (try? JSONSerialization.jsonObject(with: data)) as? [String: String],
                  item.count == 5, let format = item["format"], let sealed = sealedLengths[format],
                  let address = item["address"], address.utf8.count == 61,
                  address.range(of: "^OTH[A-Za-z2-7]{58}$", options: .regularExpression) != nil,
                  canonical(item["iv"], bytes: 12), canonical(item["salt"], bytes: 16),
                  canonical(item["data"], bytes: sealed) else {
                replyHandler(nil, "Invalid encrypted backup")
                return
            }
            query[kSecValueData as String] = data
            query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            // Add only. A second install cannot silently overwrite a surviving vault.
            replyHandler(SecItemAdd(query as CFDictionary, nil) == errSecSuccess, nil)
        case "copy":
            guard controller?.visibleToOwner == true, let text = fields["text"], text.utf8.count <= 65536 else {
                replyHandler(nil, "Copy failed")
                return
            }
            UIPasteboard.general.setItems([["public.utf8-plain-text": text]],
                options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)])
            replyHandler(true, nil)
        default:
            replyHandler(nil, "Unsupported request")
        }
    }
}
