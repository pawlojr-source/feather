//
//  LocalCertificateView.swift
//  Kwill
//

import SwiftUI
import NimbleViews

// MARK: - View
/// Sections for making, trusting and testing the Fully Local certificate.
struct LocalCertificateView: View {
	@Environment(\.scenePhase) private var _scenePhase
	
	@State private var _status: LocalCertificate.Status?
	@State private var _isWorking = false
	@State private var _isReplacePresenting = false
	@ObservedObject private var _setup = LocalSetup.shared
	@State private var _isExpanded = false
	
	private var _hasCertificate: Bool {
		guard let _status else { return false }
		return _status != .missing
	}
	
	private var _isReady: Bool {
		if case .some(.ready(_)) = _status { return true }
		return false
	}
	
	private var _canInstall: Bool {
		_setup.isShortcutDone && _isGenerated
	}
	
	/// There's a certificate that can still be used
	private var _isGenerated: Bool {
		_isReady || _status == .untrusted
	}
	
	// MARK: Body
	var body: some View {
		Group {
			if !LocalCertificate.isCustom {
				_setupSection
			}
			_statusSection
		}
		.onAppear(perform: _refresh)
		.onChange(of: _scenePhase) { phase in
			if phase == .active {
				_setup.didBecomeActive()
				_refresh()
			} else if phase == .background {
				_setup.didEnterBackground()
			}
		}
	}
	
	/// Each step unlocks the next. They fold away once iOS trusts the certificate.
	private var _setupSection: some View {
		Section {
			if _isReady {
				Button {
					withAnimation {
						_isExpanded.toggle()
					}
				} label: {
					HStack {
						Label {
							Text(verbatim: .localized("All Steps Done"))
								.foregroundColor(.primary)
						} icon: {
							Image(systemName: "checkmark.circle.fill")
								.foregroundColor(.green)
						}
						Spacer()
						Image(systemName: _isExpanded ? "chevron.up" : "chevron.down")
							.font(.footnote)
							.foregroundColor(.secondary)
					}
				}
			}
			if !_isReady || _isExpanded {
				_shortcutStep
				_generateStep
				_profileStep
				_trustStep
			}
		} header: {
			Text(verbatim: .localized("Setup"))
		}
	}
	
	private var _generateStep: some View {
		LocalSetupRow(
			number: 2,
			title: .localized("Generate Certificate"),
			state: _isGenerated ? .done : _setup.isShortcutDone ? .current : .locked,
			isWorking: _isWorking,
			detail: .localized("Kwill makes a certificate on this device. Its key never leaves it.")
		) {
			_generate()
		}
	}
	
	private var _statusSection: some View {
		Section {
			_statusRow
			
			if _hasCertificate {
				Button(String.localized("Regenerate Certificate"), systemImage: "arrow.clockwise") {
					_isReplacePresenting = true
				}
				.disabled(_isWorking)
				.alert(String.localized("Regenerate Certificate?"), isPresented: $_isReplacePresenting) {
					Button(String.localized("Regenerate"), role: .destructive) {
						_generate()
					}
					Button(String.localized("Cancel"), role: .cancel) {}
				} message: {
					Text(String.localized("You'll need to install and trust the new profile. You can then remove the old one in Settings."))
				}
			}
		}
	}
	
	@ViewBuilder
	private var _shortcutStep: some View {
		LocalSetupRow(
			number: 1,
			title: .localized("Add Shortcut"),
			state: _isReady || _setup.isShortcutDone ? .done : .current,
			isWorking: _setup.isCheckingShortcut,
			detail: _setup.didShortcutFail
				? .localized("Kwill couldn't run it. Make sure it's in Shortcuts and named Install Signing Profile.")
				: .localized("Lets Kwill open the right pages in Settings. Tap Add Shortcut, then come back here.")
		) {
			_setup.addShortcut()
		}
		
		if !_isReady, !_setup.isShortcutDone {
			HStack {
				Button(String.localized("I Already Have It")) {
					_setup.checkShortcut()
				}
				Spacer()
				Button(String.localized("Skip")) {
					_setup.isShortcutSkipped = true
				}
			}
			.font(.footnote)
			.buttonStyle(.borderless)
			.disabled(_setup.isCheckingShortcut)
		}
	}
	
	@ViewBuilder
	private var _profileStep: some View {
		LocalSetupRow(
			number: 3,
			title: .localized("Install Profile"),
			state: _isReady ? .done : !_canInstall ? .locked : _setup.isProfileDone ? .done : .current,
			isWorking: false,
			detail: _setup.didDownload
				? .localized("In Settings, tap Kwill Fully Local, then Install in the top corner. It's under General, VPN & Device Management.")
				: .localized("Safari asks to download a profile. Tap Allow, then come back here.")
		) {
			if _setup.didDownload {
				_setup.willVisitProfiles()
				_open(.profiles, title: .localized("Install Profile"), steps: .localized("Open Settings and go to General, VPN & Device Management. Tap Kwill Fully Local, then Install."))
			} else {
				_openInSafari()
			}
		}
		
		if !_isReady, _canInstall, !_setup.isProfileDetected {
			HStack {
				Button(String.localized("I Already Have It")) {
					_checkProfile()
				}
				Spacer()
				if _setup.didDownload || _setup.didVisitProfiles {
					Button(String.localized("Download Again")) {
						_setup.startOver()
						_openInSafari()
					}
				}
			}
			.font(.footnote)
			.buttonStyle(.borderless)
		}
	}
	
	@ViewBuilder
	private var _trustStep: some View {
		LocalSetupRow(
			number: 4,
			title: .localized("Trust Profile"),
			state: _isReady ? .done : _canInstall && _setup.isProfileDone ? .current : .locked,
			isWorking: false,
			detail: .localized("In Settings, turn on Kwill Fully Local. It's under General, About, Certificate Trust Settings.")
		) {
			_open(.certificateTrust, title: .localized("Trust Profile"), steps: .localized("Open Settings and go to General, About, Certificate Trust Settings. Turn on Kwill Fully Local."))
		}
		if !_isReady, _setup.isProfileDone {
			Button(String.localized("I Already Have It")) {
				_checkTrust()
			}
			.font(.footnote)
			.buttonStyle(.borderless)
		}
	}
	
	/// Without the shortcut iOS opens the wrong page, so show where to go instead
	private func _open(_ page: SettingsPage, title: String, steps: String) {
		Task { @MainActor in
			if _setup.hasShortcut, await page.open() {
				return
			}
			UIAlertController.showAlertWithOk(title: title, message: steps)
		}
	}
	
	private var _statusRow: some View {
		let (title, detail, icon, color): (String, String?, String, Color) = {
			switch _status {
			case .none:
				return (.localized("Checking"), nil, "hourglass", .secondary)
			case .some(.missing):
				return (.localized("Not Set Up"), nil, "circle.dashed", .secondary)
			case .some(.unreadable):
				return (.localized("Certificate Can't Be Read"), nil, "xmark.octagon.fill", .red)
			case .some(.expired(let date)):
				return (.localized("Expired"), .localized("Certificate ended %@", arguments: _format(date)), "xmark.octagon.fill", .red)
			case .some(.untrusted):
				return (.localized("Not Trusted Yet"), nil, "exclamationmark.triangle.fill", .orange)
			case .some(.ready(let date)):
				return (.localized("Ready"), .localized("Certificate valid until %@", arguments: _format(date)), "checkmark.seal.fill", .green)
			}
		}()
		
		return Label {
			VStack(alignment: .leading, spacing: 2) {
				Text(verbatim: "\(String.localized("Kwill Status")): \(title)")
				if let detail {
					Text(verbatim: detail)
						.font(.footnote)
						.foregroundColor(.secondary)
				}
			}
		} icon: {
			Image(systemName: icon)
				.foregroundColor(color)
		}
	}
	
	private func _format(_ date: Date) -> String {
		date.formatted(date: .long, time: .omitted)
	}
}

// MARK: - Extension: Actions
extension LocalCertificateView {
	private func _refresh() {
		Task { @MainActor in
			let result = await Task.detached {
				(status: LocalCertificate.status(), isInstalled: LocalCertificate.isProfileInstalled())
			}.value
			_status = result.status
			_setup.update(isProfileDetected: result.isInstalled)
			KwillReadiness.shared.refresh()
		}
	}
	
	private func _generate() {
		let address = LocalCertificate.defaultAddress
		_isWorking = true
		Task { @MainActor in
			let failure = await Task.detached { () -> String? in
				do {
					try LocalCertificate.generate(for: address)
					return nil
				} catch {
					return error.localizedDescription
				}
			}.value
			
			_isWorking = false
			_refresh()
			ExpiryReminders.refresh()
			
			if let failure {
				UIAlertController.showAlertWithOk(
					title: String.localized("Error"),
					message: failure,
					copyable: true
				)
			} else {
				_setup.startOver()
			}
		}
	}
		
	private func _checkProfile() {
		Task { @MainActor in
			let result = await Task.detached {
				(status: LocalCertificate.status(), isInstalled: LocalCertificate.isProfileInstalled())
			}.value
			_status = result.status
			_setup.update(isProfileDetected: result.isInstalled)
			KwillReadiness.shared.refresh()
			if result.isInstalled { return }
			switch result.status {
			case .ready(_), .untrusted:
				return
			case .missing, .unreadable, .expired(_):
				break
			}
			UIAlertController.showAlertWithOk(
				title: .localized("Profile Not Found"),
				message: .localized("The profile isn't installed yet. Download it, then install Kwill Fully Local in Settings > General > VPN & Device Management.")
			)
		}
	}
	
	private func _checkTrust() {
		Task { @MainActor in
			let result = await Task.detached {
				(status: LocalCertificate.status(), isInstalled: LocalCertificate.isProfileInstalled())
			}.value
			_status = result.status
			_setup.update(isProfileDetected: result.isInstalled)
			KwillReadiness.shared.refresh()
			let message: String
			switch result.status {
			case .ready(_):
				return
			case .untrusted:
				message = .localized("The profile is installed, but trust isn't on yet. Open Settings > General > About > Certificate Trust Settings and turn on Kwill Fully Local.")
			case .missing:
				message = .localized("No Fully Local profile was found. Install it first from the Install Profile step.")
			case .expired(_):
				message = .localized("The Fully Local certificate has expired. Generate and trust a new one.")
			case .unreadable:
				message = .localized("The Fully Local certificate can't be read. Generate a new one.")
			}
			UIAlertController.showAlertWithOk(title: .localized("Not Ready Yet"), message: message)
		}
	}

	private func _openInSafari() {
		Task { @MainActor in
			if let url = await LocalRootDownload.start() {
				await UIApplication.shared.open(url)
			} else {
				UIActivityViewController.show(activityItems: [LocalCertificate.rootURL])
			}
		}
	}
}
