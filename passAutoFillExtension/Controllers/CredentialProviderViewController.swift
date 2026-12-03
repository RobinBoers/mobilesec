//
//  CredentialProviderViewController.swift
//  passAutoFillExtension
//
//  Created by Yishi Lin on 2018/9/24.
//  Copyright © 2018 Bob Sun. All rights reserved.
//

import AuthenticationServices
import passKit

class CredentialProviderViewController: ASCredentialProviderViewController {
    private lazy var passwordsViewController: PasswordsViewController = (children.first as! UINavigationController).viewControllers.first as! PasswordsViewController

    private lazy var credentialProvider: CredentialProvider = { [unowned self] in
        CredentialProvider(viewController: self, extensionContext: extensionContext) { password in
            // From iOS 18 on, AutoFill fills in codes where a site asks for one, which makes the notification a choice.
            if #available(iOS 18.0, *), !Defaults.isCodeNotificationOn {
                return
            }
            NotificationCenterDispatcher.showOTPNotification(password: password)
        }
    }()

    private lazy var passwordsTableEntries = PasswordStore.shared.fetchPasswordEntityCoreData(withDir: false)
        .map(PasswordTableEntry.init)

    /// Whether the list was asked for a verification code rather than a password.
    private var isOneTimeCodeRequest = false

    /// Covers the sheet while the app lock is on, until the user authenticates.
    private var lockScreen: UINavigationController?

    private var afterUnlock: (() -> Void)?

    override func viewDidLoad() {
        super.viewDidLoad()
        passwordsViewController.dataSource = PasswordsTableDataSource(entries: passwordsTableEntries)
        passwordsViewController.selectionDelegate = self
        passwordsViewController.navigationItem.leftBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .cancel,
            target: self,
            action: #selector(cancel)
        )
        if AppLock.isEnabled {
            showLockScreen()
        }
    }

    override func prepareCredentialList(for serviceIdentifiers: [ASCredentialServiceIdentifier]) {
        unlock { [unowned self] in
            credentialProvider.identifier = serviceIdentifiers.first
            let url = serviceIdentifiers.first
                .map(\.identifier)
                .flatMap(URL.init)
            passwordsViewController.navigationItem.prompt = url?.host
            passwordsViewController.showPasswordsWithSuggestion(matching: url?.host ?? "")
        }
    }

    @available(iOS 18.0, *)
    override func prepareOneTimeCodeCredentialList(for serviceIdentifiers: [ASCredentialServiceIdentifier]) {
        isOneTimeCodeRequest = true
        prepareCredentialList(for: serviceIdentifiers)
    }

    @available(iOS 17.0, *)
    override func provideCredentialWithoutUserInteraction(for credentialRequest: any ASCredentialRequest) {
        if #available(iOS 18.0, *), let identity = credentialRequest.credentialIdentity as? ASOneTimeCodeCredentialIdentity {
            guard exists(identity.recordIdentifier) else {
                identity.recordIdentifier.map(CredentialIdentities.remove(path:))
                extensionContext.cancelRequest(withError: NSError(domain: ASExtensionErrorDomain, code: ASExtensionError.credentialIdentityNotFound.rawValue))
                return
            }
            if !AppLock.isEnabled, Defaults.isRememberPGPPassphraseOn {
                credentialProvider.oneTimeCodeWithoutUserInteraction(for: identity)
            } else {
                extensionContext.cancelRequest(withError: NSError(domain: ASExtensionErrorDomain, code: ASExtensionError.userInteractionRequired.rawValue))
            }
        } else if let identity = credentialRequest.credentialIdentity as? ASPasswordCredentialIdentity {
            provideCredentialWithoutUserInteraction(for: identity)
        } else {
            extensionContext.cancelRequest(withError: NSError(domain: ASExtensionErrorDomain, code: ASExtensionError.credentialIdentityNotFound.rawValue))
        }
    }

    @available(iOS 17.0, *)
    override func prepareInterfaceToProvideCredential(for credentialRequest: any ASCredentialRequest) {
        if #available(iOS 18.0, *), let identity = credentialRequest.credentialIdentity as? ASOneTimeCodeCredentialIdentity {
            guard exists(identity.recordIdentifier) else {
                identity.recordIdentifier.map(CredentialIdentities.remove(path:))
                prepareOneTimeCodeCredentialList(for: [identity.serviceIdentifier])
                return
            }
            unlock { [unowned self] in
                credentialProvider.oneTimeCode(for: identity)
            }
        } else if let identity = credentialRequest.credentialIdentity as? ASPasswordCredentialIdentity {
            prepareInterfaceToProvideCredential(for: identity)
        }
    }

    override func provideCredentialWithoutUserInteraction(for credentialIdentity: ASPasswordCredentialIdentity) {
        credentialProvider.identifier = credentialIdentity.serviceIdentifier
        guard exists(credentialIdentity) else {
            removeSuggestion(credentialIdentity)
            extensionContext.cancelRequest(withError: NSError(domain: ASExtensionErrorDomain, code: ASExtensionError.credentialIdentityNotFound.rawValue))
            return
        }
        if !AppLock.isEnabled, Defaults.isRememberPGPPassphraseOn {
            credentialProvider.credentialsWithoutUserInteraction(for: credentialIdentity)
        } else {
            extensionContext.cancelRequest(withError: NSError(domain: ASExtensionErrorDomain, code: ASExtensionError.userInteractionRequired.rawValue))
        }
    }

    override func prepareInterfaceToProvideCredential(for credentialIdentity: ASPasswordCredentialIdentity) {
        guard exists(credentialIdentity) else {
            removeSuggestion(credentialIdentity)
            prepareCredentialList(for: [credentialIdentity.serviceIdentifier])
            return
        }
        unlock { [unowned self] in
            credentialProvider.credentials(for: credentialIdentity)
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        (lockScreen?.viewControllers.first as? AppLockViewController)?.authenticateOnce()
    }

    /// Runs `action` once the app lock is passed. Face ID can fail by itself while the sheet comes up,
    /// so a failure leaves the lock screen up to try again rather than closing the sheet.
    private func unlock(then action: @escaping () -> Void) {
        loadViewIfNeeded()
        guard lockScreen != nil else {
            action()
            return
        }
        afterUnlock = action
    }

    private func showLockScreen() {
        let lock = AppLockViewController()
        lock.navigationItem.leftBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .cancel,
            target: self,
            action: #selector(cancel)
        )
        lock.onUnlock = { [weak self] in
            guard let self, let lockScreen else {
                return
            }
            lockScreen.willMove(toParent: nil)
            lockScreen.view.removeFromSuperview()
            lockScreen.removeFromParent()
            self.lockScreen = nil
            let action = afterUnlock
            afterUnlock = nil
            action?()
        }
        let navigation = UINavigationController(rootViewController: lock)
        addChild(navigation)
        navigation.view.frame = view.bounds
        navigation.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(navigation.view)
        navigation.didMove(toParent: self)
        lockScreen = navigation
    }

    private func exists(_ credentialIdentity: ASPasswordCredentialIdentity) -> Bool {
        exists(credentialIdentity.recordIdentifier)
    }

    private func exists(_ recordIdentifier: String?) -> Bool {
        recordIdentifier.flatMap(PasswordStore.shared.fetchPasswordEntity(with:)) != nil
    }

    private func removeSuggestion(_ credentialIdentity: ASPasswordCredentialIdentity) {
        if let path = credentialIdentity.recordIdentifier {
            CredentialIdentities.remove(path: path)
        }
    }

    @objc
    private func cancel(_: AnyObject?) {
        extensionContext.cancelRequest(withError: NSError(domain: "PassExtension", code: 0))
    }
}

extension CredentialProviderViewController: PasswordSelectionDelegate {
    func selected(password: PasswordTableEntry) {
        if #available(iOS 18.0, *), isOneTimeCodeRequest {
            credentialProvider.persistAndProvideOneTimeCode(with: password.passwordEntity.path)
        } else {
            credentialProvider.persistAndProvideCredentials(with: password.passwordEntity.path)
        }
    }
}
