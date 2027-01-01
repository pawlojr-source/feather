//
//  DeveloperAccountView.swift
//  Kwill
//

import SwiftUI
import NimbleViews

// MARK: - View
struct DeveloperAccountView: View {
	@ObservedObject private var _account = DeveloperAccount.shared
	@ObservedObject private var _secretHealth = SecretHealth.shared
	
	@State private var _keyID = ""
	@State private var _issuerID = ""
	@State private var _privateKey: String?
	@State private var _keyFileName: String?
	
	@State private var _certificate: DeveloperAccount.Certificate?
	@State private var _certificateMessage: String?
	@State private var _prefix = ""
	@State private var _profileKind: DeveloperAccount.Kind = .adHoc
	
	@State private var _isWorking = false
	@State private var _isImporting = false
	@State private var _isCreatingCertificate = false
	@State private var _isImportingP12 = false
	@State private var _isUnlinkPresenting = false
	@State private var _isFinishPrompting = false
	
	// MARK: Body
	var body: some View {
		NBList(.localized("Developer Account")) {
			if _account.isLinked {
				_certificateSection
				_profileSection
				_devicesSection
				_unlinkSection
			} else {
				_stepsSection
				_keySection
			}
			_secretsSection
		}
		.disabled(_isWorking)
		.overlay {
			if _isWorking {
				ProgressView()
			}
		}
		.task(id: _account.isLinked) {
			await _loadCertificate()
		}
		.sheet(isPresented: $_isImporting) {
			FileImporterRepresentableView(
				allowedContentTypes: [.p8],
				onDocumentsPicked: { urls in
					guard let url = urls.first else { return }
					_readKey(url)
				}
			)
			.ignoresSafeArea()
		}
		.sheet(isPresented: $_isImportingP12) {
			ImportP12View {
				Task { await _loadCertificate() }
			}
		}
		.sheet(isPresented: $_isCreatingCertificate) {
			CreateCertificateView {
				Task { await _loadCertificate() }
			}
		}
		.alert(.localized("Finish Certificate Setup"), isPresented: $_isFinishPrompting) {
			Button(.localized("Import .p12")) {
				_isImportingP12 = true
			}
			Button(.localized("Create Certificate")) {
				_isCreatingCertificate = true
			}
			Button(.localized("I Already Have It")) {
				_checkExistingP12()
			}
			Button(.localized("Later"), role: .cancel) {}
		} message: {
			Text(.localized("Your developer account is linked, but Kwill doesn't have a working .p12 for it yet. Import one or create one to finish setup."))
		}
	}
		
	private var _secretsSection: some View {
		Section {
			Label {
				VStack(alignment: .leading, spacing: 2) {
					Text(.localized("Reinstalling Kwill"))
					Text(verbatim: _secretHealth.status.message ?? .localized("Checking whether your saved keys will survive reinstalling Kwill…"))
						.font(.footnote)
						.foregroundColor(.secondary)
				}
			} icon: {
				Image(systemName: _secretHealth.status.survival == .survives ? "checkmark.shield.fill" : "exclamationmark.shield.fill")
					.foregroundColor(_secretHealth.status.survival == .survives ? .green : .orange)
			}
		} header: {
			Text(.localized("Saved Keys"))
		}
	}

	// MARK: Linking
	
	private var _stepsSection: some View {
		Section {
			Button(String.localized("Open App Store Connect"), systemImage: "safari") {
				UIApplication.open("https://appstoreconnect.apple.com/access/integrations/api")
			}
		} footer: {
			Text(verbatim: .localized("This needs a paid Apple developer account.\n\n1. Sign in, then go to Users and Access, Integrations, App Store Connect API.\n2. Under Team Keys, add a key with Admin access.\n3. Download it. Apple only lets you do that once.\n4. Import it below and copy the two IDs from the same page."))
		}
	}
	
	private var _keySection: some View {
		Section {
			Button {
				_isImporting = true
			} label: {
				HStack {
					Text(verbatim: .localized("Import Key File"))
					Spacer()
					if let _keyFileName {
						Text(verbatim: _keyFileName)
							.foregroundColor(.secondary)
							.lineLimit(1)
							.truncationMode(.middle)
					}
				}
			}
			TextField(String.localized("Key ID"), text: $_keyID)
				.textInputAutocapitalization(.characters)
				.autocorrectionDisabled()
			TextField(String.localized("Issuer ID"), text: $_issuerID)
				.textInputAutocapitalization(.never)
				.autocorrectionDisabled()
			Button(String.localized("Link Account"), systemImage: "link") {
				_link()
			}
			.disabledAppearance(_privateKey == nil || _trimmed(_keyID).isEmpty || _trimmed(_issuerID).isEmpty)
			.disabled(_privateKey == nil || _trimmed(_keyID).isEmpty || _trimmed(_issuerID).isEmpty)
		} footer: {
			Text(verbatim: .localized("The key is kept on this device and only used to talk to Apple. Kwill adds certificates, identifiers, devices and profiles when you ask it to, and never removes anything from your account."))
		}
	}
	
	// MARK: Linked
	
	private var _certificateSection: some View {
		Section {
			if let _certificate {
				Label {
					VStack(alignment: .leading, spacing: 2) {
						Text(verbatim: _certificate.name)
						Text(verbatim: "\(String.localized("Until")) \(_certificate.expiration.formatted(date: .abbreviated, time: .omitted))")
							.font(.footnote)
							.foregroundColor(.secondary)
					}
				} icon: {
					Image(systemName: "checkmark.seal.fill")
						.foregroundColor(.green)
				}
			} else {
				Text(verbatim: _certificateMessage ?? .localized("Checking"))
					.foregroundColor(.secondary)
			}
			
			Button(String.localized("Import .p12"), systemImage: "square.and.arrow.down") {
				_isImportingP12 = true
			}
			if _certificate == nil {
				Button(String.localized("I Already Have It"), systemImage: "checkmark.seal") {
					_checkExistingP12()
				}
			}
			Button(
				_certificate == nil ? String.localized("Create Certificate") : String.localized("Create New Certificate"),
				systemImage: "plus"
			) {
				_isCreatingCertificate = true
			}
			
			if let url = _account.createdP12 {
				Button(String.localized("Share .p12 Made by Kwill"), systemImage: "square.and.arrow.up") {
					UIActivityViewController.show(activityItems: [url])
				}
			}
		} header: {
			Text(verbatim: .localized("Certificate"))
		} footer: {
			Text(verbatim: .localized("Kwill uses any .p12 you've added that belongs to this account. If you have the one your profiles were made with, import it here. Otherwise, create one."))
		}
	}
	
	private var _wildcard: String? {
		DeveloperAccount.pattern(from: _trimmed(_prefix))
	}
	
	private var _profileSection: some View {
		Section {
			Picker(String.localized("Type"), selection: $_profileKind) {
				ForEach(DeveloperAccount.Kind.allCases) { kind in
					Text(verbatim: kind.title).tag(kind)
				}
			}
			TextField(String.localized("Identifier, such as com.example.*"), text: $_prefix)
				.textInputAutocapitalization(.never)
				.autocorrectionDisabled()
				.keyboardType(.URL)
			Button(
				_wildcard.map { String.localized("Add Profile for %@", arguments: $0) } ?? String.localized("Add Profile"),
				systemImage: "doc.badge.plus"
			) {
				if let _wildcard {
					_createProfile(_wildcard)
				}
			}
			.disabledAppearance(_wildcard == nil || _certificate == nil)
			.disabled(_wildcard == nil || _certificate == nil)
		} header: {
			Text(verbatim: .localized("Profile"))
		} footer: {
			Text(verbatim: .localized("Kwill uses a matching profile from your account if there is one. When you sign an app that nothing covers, it does this by itself and asks before making a new one. New profiles include every iPhone and iPad registered on the account."))
		}
	}
	
	private var _devicesSection: some View {
		Section {
			NavigationLink(destination: DevicesView()) {
				Label(.localized("Devices"), systemImage: "ipad.and.iphone")
			}
		}
	}
	
	private var _unlinkSection: some View {
		Section {
			Button(String.localized("Unlink Account"), role: .destructive) {
				_isUnlinkPresenting = true
			}
			.alert(String.localized("Unlink Account?"), isPresented: $_isUnlinkPresenting) {
				Button(String.localized("Unlink"), role: .destructive) {
					WorkGuard.whenIdle {
						_account.unlink()
					}
				}
				Button(String.localized("Cancel"), role: .cancel) {}
			} message: {
				Text(verbatim: .localized("Kwill forgets the key. Your certificates and profiles stay. To turn the key off for good, revoke it on App Store Connect."))
			}
		}
	}
}

// MARK: - Extension: Actions
extension DeveloperAccountView {
	private func _trimmed(_ text: String) -> String {
		text.trimmingCharacters(in: .whitespacesAndNewlines)
	}
	
	private func _readKey(_ url: URL) {
		defer { try? FileManager.default.removeItem(at: url) }
		_privateKey = try? String(contentsOf: url, encoding: .utf8)
		_keyFileName = url.lastPathComponent
		
		// Apple names the file after the key
		let name = url.deletingPathExtension().lastPathComponent
		if _keyID.isEmpty, name.hasPrefix("AuthKey_") {
			_keyID = String(name.dropFirst("AuthKey_".count))
		}
	}
	
	private func _link() {
		guard let _privateKey else { return }
		let credentials = DeveloperAPI.Credentials(
			keyID: _trimmed(_keyID),
			issuerID: _trimmed(_issuerID),
			privateKey: _privateKey
		)
		_run(failure: .localized("Couldn't Link the Account")) {
			try await _account.link(credentials)
			self._privateKey = nil
			_keyFileName = nil
			_keyID = ""
			_issuerID = ""
			await _loadCertificate()
			if _certificate == nil {
				_isFinishPrompting = true
			}
		}
	}
		
	private func _checkExistingP12() {
		Task { @MainActor in
			await _loadCertificate()
			if _certificate == nil {
				UIAlertController.showAlertWithOk(
					title: .localized("No Working .p12 Found"),
					message: _certificateMessage ?? .localized("Import a .p12 that belongs to this developer account, or create one.")
				)
			} else {
				KwillReadiness.shared.refresh()
			}
		}
	}

	private func _createProfile(_ wildcard: String) {
		let kind = _profileKind
		_run(failure: .localized("Couldn't Add the Profile")) {
			let isFound = try await _account.addExistingProfile(for: "\(wildcard.dropLast())app", pattern: wildcard, kind: kind)
			if !isFound {
				try await _account.createProfile(for: wildcard, kind: kind)
			}
			_prefix = ""
			UIAlertController.showAlertWithOk(
				title: isFound ? String.localized("Profile Found") : String.localized("Profile Created"),
				message: isFound
					? String.localized("Your account already had a profile for %@. It's in your certificates.", arguments: wildcard)
					: String.localized("The profile for %@ is in your certificates.", arguments: wildcard)
			)
		}
	}
	
	private func _run(failure title: String, _ action: @escaping @MainActor () async throws -> Void) {
		_isWorking = true
		Task { @MainActor in
			defer { _isWorking = false }
			do {
				try await action()
			} catch {
				UIAlertController.showAlertWithOk(
					title: title,
					message: error.localizedDescription,
					copyable: true
				)
			}
		}
	}
	
	@MainActor
	private func _loadCertificate() async {
		_certificate = nil
		_certificateMessage = nil
		guard _account.isLinked else { return }
		do {
			_certificate = try await _account.certificate()
		} catch {
			_certificateMessage = error.localizedDescription
		}
	}
}
