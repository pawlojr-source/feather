//
//  LocalCertificateView.swift
//  Quill
//

import SwiftUI
import NimbleViews

// MARK: - View
/// Sections for making, trusting and testing the Fully Local certificate.
struct LocalCertificateView: View {
	@Environment(\.scenePhase) private var _scenePhase
	@AppStorage(LocalCertificate.addressKey) private var _address: String = LocalCertificate.defaultAddress
	
	@State private var _status: LocalCertificate.Status?
	@State private var _isWorking = false
	@State private var _isReplacePresenting = false
	@ObservedObject private var _setup = LocalSetup.shared
	@State private var _report: LocalHTTPSCheck.Report?
	@State private var _isReportPresenting = false
	
	private var _hasCertificate: Bool {
		guard let _status else { return false }
		return _status != .missing
	}
	
	private var _needsTrust: Bool {
		_status == .untrusted && !LocalCertificate.isCustom
	}
	
	// MARK: Body
	var body: some View {
		Group {
			_certificateSection
			if _needsTrust {
				_checklistSection
			}
			_addressSection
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
	
	private var _certificateSection: some View {
		Section {
			_statusRow
			
			Button(
				_hasCertificate ? String.localized("Replace Certificate") : String.localized("Generate Certificate"),
				systemImage: "wand.and.stars"
			) {
				if _hasCertificate {
					_isReplacePresenting = true
				} else {
					_generate()
				}
			}
			.disabled(_isWorking)
			.alert(String.localized("Replace Certificate?"), isPresented: $_isReplacePresenting) {
				Button(String.localized("Replace"), role: .destructive) {
					_generate()
				}
				Button(String.localized("Cancel"), role: .cancel) {}
			} message: {
				Text(String.localized("You'll need to trust the new one in Settings. You can then remove the old one there."))
			}
			
			Button(String.localized("Test Connection"), systemImage: "checkmark.shield") {
				_testConnection()
			}
			.disabled(_isWorking || !_hasCertificate)
			.alert(String.localized("Test Connection"), isPresented: $_isReportPresenting, presenting: _report) { report in
				if let address = report.address {
					Button(String.localized("Copy Address for Safari")) {
						UIPasteboard.general.string = address
					}
				}
				if let url = report.logURL {
					Button(String.localized("Share Log")) {
						UIActivityViewController.show(activityItems: [url])
					}
				}
				Button(String.localized("OK"), role: .cancel) {}
			} message: { report in
				Text(verbatim: report.text)
			}
		} footer: {
			Text(String.localized("The certificate is made on this device and its key never leaves it. It only works for the address below. Install logs are saved in Quill's folder in Files."))
		}
	}
	
	/// Only shown until iOS trusts the certificate. Each step unlocks the next.
	private var _checklistSection: some View {
		Section {
			_shortcutStep
			_profileStep
			_trustStep
		} header: {
			Text(verbatim: .localized("Finish Setup"))
		}
	}
	
	@ViewBuilder
	private var _shortcutStep: some View {
		LocalSetupRow(
			number: 1,
			title: .localized("Add Shortcut"),
			state: _setup.isShortcutDone ? .done : .current,
			isWorking: _setup.isCheckingShortcut,
			detail: _setup.didShortcutFail
				? .localized("Quill couldn't run it. Make sure it's in Shortcuts and named Quill Settings.")
				: .localized("Lets Quill open the right pages in Settings. Tap Add Shortcut, then come back here.")
		) {
			_setup.addShortcut()
		}
		
		if !_setup.isShortcutDone {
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
			number: 2,
			title: .localized("Install Profile"),
			state: !_setup.isShortcutDone ? .locked : _setup.isProfileDone ? .done : .current,
			isWorking: false,
			detail: _setup.didDownload
				? .localized("In Settings, tap Quill Fully Local, then Install in the top corner. It's under General, VPN & Device Management.")
				: .localized("Safari asks to download a profile. Tap Allow, then come back here.")
		) {
			if _setup.didDownload {
				_setup.willVisitProfiles()
				_open(.profiles, title: .localized("Install Profile"), steps: .localized("Open Settings and go to General, VPN & Device Management. Tap Quill Fully Local, then Install."))
			} else {
				_openInSafari()
			}
		}
		
		// iOS can't always tell if it's there, so there's a way back
		if _setup.isShortcutDone, !_setup.isProfileDetected, _setup.didDownload || _setup.didVisitProfiles {
			Button(String.localized("Download Again")) {
				_setup.startOver()
				_openInSafari()
			}
			.font(.footnote)
			.buttonStyle(.borderless)
		}
	}
	
	private var _trustStep: some View {
		LocalSetupRow(
			number: 3,
			title: .localized("Trust Profile"),
			state: _setup.isShortcutDone && _setup.isProfileDone ? .current : .locked,
			isWorking: false,
			detail: .localized("In Settings, turn on Quill Fully Local. It's under General, About, Certificate Trust Settings.")
		) {
			_open(.certificateTrust, title: .localized("Trust Profile"), steps: .localized("Open Settings and go to General, About, Certificate Trust Settings. Turn on Quill Fully Local."))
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
	
	private var _addressSection: some View {
		Section {
			TextField(LocalCertificate.defaultAddress, text: $_address)
				.textInputAutocapitalization(.never)
				.autocorrectionDisabled()
				.keyboardType(.URL)
			
			if _address != LocalCertificate.defaultAddress {
				Button(String.localized("Use Default Address"), systemImage: "arrow.uturn.backward") {
					_address = LocalCertificate.defaultAddress
				}
			}
		} header: {
			Text(String.localized("Address"))
		} footer: {
			Text(String.localized("iOS shows this when it asks to install an app. It must be a web address that points to 127.0.0.1. Replace the certificate after changing it."))
		}
	}
	
	@ViewBuilder
	private var _statusRow: some View {
		switch _status {
		case .none:
			Label(String.localized("Checking"), systemImage: "hourglass")
				.foregroundColor(.secondary)
		case .some(.missing):
			Label(String.localized("Not set up"), systemImage: "circle.dashed")
				.foregroundColor(.secondary)
		case .some(.unreadable):
			Label(String.localized("Certificate can't be read"), systemImage: "xmark.octagon.fill")
				.foregroundColor(.red)
		case .some(.expired(let date)):
			Label("\(String.localized("Expired")) \(_format(date))", systemImage: "xmark.octagon.fill")
				.foregroundColor(.red)
		case .some(.untrusted):
			Label(String.localized("Not trusted yet"), systemImage: "exclamationmark.triangle.fill")
				.foregroundColor(.orange)
		case .some(.ready(let date)):
			Label("\(String.localized("Ready until")) \(_format(date))", systemImage: "checkmark.seal.fill")
				.foregroundColor(.green)
		}
	}
	
	private func _format(_ date: Date) -> String {
		date.formatted(date: .abbreviated, time: .omitted)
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
		}
	}
	
	private func _generate() {
		let address = _address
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
	
	private func _openInSafari() {
		Task { @MainActor in
			if let url = await LocalRootDownload.start() {
				await UIApplication.shared.open(url)
			} else {
				UIActivityViewController.show(activityItems: [LocalCertificate.rootURL])
			}
		}
	}
	
	private func _testConnection() {
		_isWorking = true
		Task { @MainActor in
			_report = await LocalHTTPSCheck.run()
			_isWorking = false
			_isReportPresenting = true
			_refresh()
		}
	}
}
