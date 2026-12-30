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
	@State private var _isDownloadPresenting = false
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
			_addressSection
		}
		.onAppear(perform: _refresh)
		.onChange(of: _scenePhase) { phase in
			if phase == .active {
				_refresh()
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
			.background(_downloadAlert)
			.alert(String.localized("Replace Certificate?"), isPresented: $_isReplacePresenting) {
				Button(String.localized("Replace"), role: .destructive) {
					_generate()
				}
				Button(String.localized("Cancel"), role: .cancel) {}
			} message: {
				Text(String.localized("You'll need to trust the new one in Settings. You can then remove the old one there."))
			}
			
			if _needsTrust {
				_trustSteps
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
	
	/// Kept apart from the button, which already has an alert of its own
	private var _downloadAlert: some View {
		Color.clear
			.alert(String.localized("Download the Profile"), isPresented: $_isDownloadPresenting) {
				Button(String.localized("Continue in Safari")) {
					_openInSafari()
				}
				Button(String.localized("Save File Instead")) {
					UIActivityViewController.show(activityItems: [LocalCertificate.rootURL])
				}
			} message: {
				Text(String.localized("Tap Allow when Safari asks to download a profile, then come back to Quill."))
			}
	}
	
	/// Only shown until iOS trusts the certificate
	@ViewBuilder
	private var _trustSteps: some View {
		VStack(alignment: .leading, spacing: 6) {
			Button(String.localized("Add Shortcut"), systemImage: "plus.square.on.square") {
				UIApplication.shared.open(SettingsPage.shortcutURL)
			}
			Text(verbatim: .localized("The two buttons below use it to open the right page in Settings. You only have to add it once."))
				.font(.footnote)
				.foregroundColor(.secondary)
		}
		_step(
			String.localized("Install Profile"),
			systemImage: "1.circle",
			steps: String.localized("In Settings, go to General, VPN & Device Management. Tap Quill Fully Local, then Install."),
			page: .profiles
		)
		_step(
			String.localized("Open Trust Settings"),
			systemImage: "2.circle",
			steps: String.localized("In Settings, go to General, About, Certificate Trust Settings. Turn on Quill Fully Local."),
			page: .certificateTrust
		)
	}
	
	private func _step(_ title: String, systemImage: String, steps: String, page: SettingsPage) -> some View {
		VStack(alignment: .leading, spacing: 6) {
			Button(title, systemImage: systemImage) {
				Task { @MainActor in
					if !(await page.open()) {
						UIAlertController.showAlertWithOk(title: title, message: steps)
					}
				}
			}
			Text(verbatim: steps)
				.font(.footnote)
				.foregroundColor(.secondary)
		}
		.disabled(_isWorking)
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
			_status = await Task.detached { LocalCertificate.status() }.value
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
				_isDownloadPresenting = true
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
