//
//  LocalSetup.swift
//  Kwill
//

import UIKit

/// Keeps track of the steps that make iOS trust the Fully Local certificate.
@MainActor
final class LocalSetup: ObservableObject {
	static let shared = LocalSetup()
	
	/// The shortcut opens this, which brings the user back and proves that it works
	static let shortcutReply = URL(string: "kwill://shortcut-ok")!
	
	/// The shortcut that opens pages in Settings has run at least once
	@Published private(set) var hasShortcut: Bool
	@Published private(set) var isCheckingShortcut = false
	@Published private(set) var didShortcutFail = false
	/// Do the Settings steps by hand instead
	@Published var isShortcutSkipped = false
	
	/// Safari has fetched the profile
	@Published var didDownload = false
	/// iOS says the profile is there
	@Published private(set) var isProfileDetected = false
	/// The page to install it on was opened, in case iOS doesn't say
	@Published private(set) var didVisitProfiles: Bool
	
	private static let _shortcutName = "settingsShortcut"
	private static let _visitedKey = "Quill.didVisitProfiles"
	
	private var _didLeave = false
	private var _isAddingShortcut = false
	private var _isVisitingProfiles = false
	
	private init() {
		hasShortcut = SecretStore.read(Self._shortcutName) != nil
		didVisitProfiles = UserDefaults.standard.bool(forKey: Self._visitedKey)
	}
	
	var isShortcutDone: Bool { hasShortcut || isShortcutSkipped }
	var isProfileDone: Bool { isProfileDetected || didVisitProfiles }
	
	// MARK: Shortcut
	
	func addShortcut() {
		_didLeave = false
		_isAddingShortcut = true
		didShortcutFail = false
		UIApplication.shared.open(SettingsPage.shortcutURL)
	}
	
	/// iOS can't say whether a shortcut exists, so run it and see if it comes back.
	func checkShortcut() {
		_didLeave = false
		_isAddingShortcut = false
		didShortcutFail = false
		isCheckingShortcut = true
		Task {
			if !(await SettingsPage.runShortcut(opening: Self.shortcutReply.absoluteString)) {
				isCheckingShortcut = false
				didShortcutFail = true
			}
		}
	}
	
	func shortcutReplied() {
		isCheckingShortcut = false
		_isAddingShortcut = false
		didShortcutFail = false
		hasShortcut = true
		// kept through a reinstall, just like the shortcut
		try? SecretStore.save(Data([1]), as: Self._shortcutName)
	}
	
	// MARK: Profile
	
	/// Call this when there's a new certificate to trust.
	func startOver() {
		didDownload = false
		isProfileDetected = false
		_setVisited(false)
	}
	
	func willVisitProfiles() {
		_didLeave = false
		_isVisitingProfiles = true
	}
	
	func update(isProfileDetected: Bool) {
		self.isProfileDetected = isProfileDetected
	}
	
	private func _setVisited(_ value: Bool) {
		didVisitProfiles = value
		UserDefaults.standard.set(value, forKey: Self._visitedKey)
	}
	
	// MARK: Coming and going
	
	func didEnterBackground() {
		_didLeave = true
	}
	
	func didBecomeActive() {
		guard _didLeave else { return }
		_didLeave = false
		
		if _isVisitingProfiles {
			_isVisitingProfiles = false
			_setVisited(true)
		}
		
		if _isAddingShortcut {
			_isAddingShortcut = false
			checkShortcut()
		} else if isCheckingShortcut {
			Task {
				// the reply arrives at about the same time
				try? await Task.sleep(nanoseconds: 1_500_000_000)
				if isCheckingShortcut {
					isCheckingShortcut = false
					didShortcutFail = true
				}
			}
		}
	}
}
