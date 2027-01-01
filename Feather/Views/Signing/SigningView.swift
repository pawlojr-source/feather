//
//  SigningView.swift
//  Feather
//
//  Created by samara on 14.04.2025.
//

import CoreData
import NimbleExtensions
import SwiftUI
import PhotosUI
import NimbleViews

// MARK: - View
struct SigningView: View {
	@Environment(\.dismiss) var dismiss
	@StateObject private var _optionsManager = OptionsManager.shared
	
	@State private var _temporaryOptions: Options = OptionsManager.shared.options
	@State private var _temporaryCertificate: Int
	/// Set once a certificate is picked by hand, so it isn't changed afterwards
	@State private var _didChooseCertificate = false
	@State private var _isPrepared = false
	@ObservedObject private var _account = DeveloperAccount.shared
	@State private var _isCreatingProfile = false
	@State private var _isCreatingCertificate = false
	@State private var _isImportingP12 = false
	@State private var _lookup: Lookup = .searching
	@State private var _lookupCount = 0
	
	/// Where looking for a profile on the developer account has got to
	private enum Lookup: Equatable {
		case searching
		case notFound
		case needsP12
		case failed(String)
	}
	@State private var _isAltPickerPresenting = false
	@State private var _isFilePickerPresenting = false
	@State private var _isImagePickerPresenting = false
	@State private var _isSigning = false
	/// The app and its extensions, as they were imported
	@State private var _parts: [AppPart]?
	@State private var _info: [String: Any] = [:]
	@State private var _check: AppCheck?
	@State private var _isCreatingProfiles = false
	@State private var _selectedPhoto: PhotosPickerItem? = nil
	@State var appIcon: UIImage?
	
	// MARK: Fetch
	@FetchRequest(
		entity: CertificatePair.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \CertificatePair.date, ascending: false)],
		animation: .snappy
	) private var certificates: FetchedResults<CertificatePair>
	
	private func _selectedCert() -> CertificatePair? {
		guard certificates.indices.contains(_temporaryCertificate) else { return nil }
		return certificates[_temporaryCertificate]
	}
	
	private var _certificateBinding: Binding<Int> {
		Binding(
			get: { _temporaryCertificate },
			set: {
				_temporaryCertificate = $0
				_didChooseCertificate = true
			}
		)
	}
	
	private var _certificateProblem: String? {
		guard _temporaryOptions.signingOption == .default, let cert = _selectedCert() else { return nil }
		return ProfileMatcher.problem(with: cert, for: _temporaryOptions.appIdentifier ?? app.identifier)
	}
	
	var app: AppInfoPresentable
	
	init(app: AppInfoPresentable) {
		self.app = app
		__temporaryCertificate = State(initialValue: 0)
	}
		
	// MARK: Body
	var body: some View {
		NBNavigationView("", displayMode: .inline) {
			Form {
				_customizationOptions(for: app)
				_cert()
				_checkSection()
				_customizationProperties(for: app)
				
				// room for the button
				Rectangle()
					.foregroundStyle(.clear)
					.frame(height: 30)
					.listRowBackground(EmptyView())
			}
			.overlay {
				VStack(spacing: 0) {
					Spacer()
					NBVariableBlurView()
						.frame(height: UIDevice.current.userInterfaceIdiom == .pad ? 60 : 80)
						.rotationEffect(.degrees(180))
						.overlay {
							Button {
								_start()
							} label: {
								NBSheetButton(title: .localized("Start Signing"), style: .prominent)
									.padding()
							}
							.buttonStyle(.plain)
							.offset(y: UIDevice.current.userInterfaceIdiom == .pad ? -20 : -40)
						}
				}
				.ignoresSafeArea(edges: .bottom)
			}

			.toolbar {
				NBToolbarButton(role: .dismiss)
				ToolbarItem(placement: .principal) {
					Image("Glyph")
						.resizable()
						.scaledToFit()
						.frame(height: 38)
				}
				NBToolbarButton(
					.localized("Reset"),
					style: .text,
					placement: .topBarTrailing
				) {
					_temporaryOptions = OptionsManager.shared.options
					appIcon = nil
					_didChooseCertificate = false
					_selectMatchingCertificate(for: app.identifier)
				}
			}
			.sheet(isPresented: $_isAltPickerPresenting) { SigningAlternativeIconView(app: app, appIcon: $appIcon, isModifing: .constant(true)) }
			.sheet(isPresented: $_isFilePickerPresenting) {
				FileImporterRepresentableView(
					allowedContentTypes:  [.image],
					onDocumentsPicked: { urls in
						guard let selectedFileURL = urls.first else { return }
						self.appIcon = UIImage.fromFile(selectedFileURL)?.resizeToSquare()
					}
				)
				.ignoresSafeArea()
			}
			.photosPicker(isPresented: $_isImagePickerPresenting, selection: $_selectedPhoto)
			.onChange(of: _selectedPhoto) { newValue in
				guard let newValue else { return }
				
				Task {
					if let data = try? await newValue.loadTransferable(type: Data.self),
					   let image = UIImage(data: data)?.resizeToSquare() {
						appIcon = image
					}
				}
			}
			.disabled(_isSigning)
			.animation(.smooth, value: _isSigning)
		}
		.task(id: _checkID) {
			await _runCheck()
		}
		.onChange(of: _temporaryOptions.appIdentifier) { identifier in
			_selectMatchingCertificate(for: identifier ?? app.identifier)
		}
		.task(id: "\(_missingIdentifier ?? "")|\(_lookupCount)") {
			await _lookUpProfile()
		}
		.sheet(isPresented: $_isCreatingCertificate) {
			CreateCertificateView {
				_lookupCount += 1
			}
		}
		.sheet(isPresented: $_isImportingP12) {
			ImportP12View {
				_lookupCount += 1
			}
		}
		.onChange(of: certificates.count) { _ in
			_selectMatchingCertificate(for: _temporaryOptions.appIdentifier ?? app.identifier)
		}
		.onAppear {
			guard !_isPrepared else { return }
			_isPrepared = true
			
			if let memory = SigningMemory.load(for: app.identifier, signed: app.isSigned) {
				_restore(memory)
				return
			}
			
			_selectMatchingCertificate(
				for: app.identifier.flatMap { _temporaryOptions.identifiers[$0] } ?? app.identifier
			)
			
			// ppq protection
			if
				_optionsManager.options.ppqProtection,
				let identifier = app.identifier,
				let cert = _selectedCert(),
				cert.ppQCheck
			{
				_temporaryOptions.appIdentifier = "\(identifier).\(_optionsManager.options.ppqString)"
			}
			
			if
				let currentBundleId = app.identifier,
				let newBundleId = _temporaryOptions.identifiers[currentBundleId]
			{
				_temporaryOptions.appIdentifier = newBundleId
			}
			
			if
				let currentName = app.name,
				let newName = _temporaryOptions.displayNames[currentName]
			{
				_temporaryOptions.appName = newName
			}
		}
	}
}

// MARK: - Extension: View
extension SigningView {
	@ViewBuilder
	private func _customizationOptions(for app: AppInfoPresentable) -> some View {
		NBSection(.localized("Customization")) {
			Menu {
				Button(.localized("Select Alternative Icon"), systemImage: "app.dashed") { _isAltPickerPresenting = true }
				Button(.localized("Choose from Files"), systemImage: "folder") { _isFilePickerPresenting = true }
				Button(.localized("Choose from Photos"), systemImage: "photo") { _isImagePickerPresenting = true }
			} label: {
				if let icon = appIcon {
					Image(uiImage: icon)
						.appIconStyle()
				} else {
					FRAppIconView(app: app, size: 56)
				}
			}
			
			_infoCell(.localized("Name"), desc: _temporaryOptions.appName ?? app.name) {
				SigningPropertiesView(
					title: .localized("Name"),
					initialValue: _temporaryOptions.appName ?? (app.name ?? ""),
					bindingValue: $_temporaryOptions.appName
				)
			}
			_infoCell(.localized("Identifier"), desc: _temporaryOptions.appIdentifier ?? app.identifier) {
				SigningPropertiesView(
					title: .localized("Identifier"),
					initialValue: _temporaryOptions.appIdentifier ?? (app.identifier ?? ""),
					bindingValue: $_temporaryOptions.appIdentifier
				)
			}
			_infoCell(.localized("Version"), desc: _temporaryOptions.appVersion ?? app.version) {
				SigningPropertiesView(
					title: .localized("Version"),
					initialValue: _temporaryOptions.appVersion ?? (app.version ?? ""),
					bindingValue: $_temporaryOptions.appVersion
				)
			}
		}
	}
	
	@ViewBuilder
	private func _cert() -> some View {
		NBSection(.localized("Signing")) {
			if let cert = _selectedCert() {
				NavigationLink {
					CertificatesView(selectedCert: _certificateBinding)
				} label: {
					CertificatesCellView(
						cert: cert
					)
					// the cell only reads its profile once
					.id(cert.uuid)
				}
				if let problem = _certificateProblem {
					Label(problem, systemImage: "exclamationmark.triangle.fill")
						.font(.footnote)
						.foregroundColor(.orange)
				}
			} else {
				Text(.localized("No Certificate"))
					.font(.footnote)
					.foregroundColor(.disabled())
			}
			_accountRows()
		}
	}
	
	/// The app's identifier, if no certificate covers it and an account is linked
	private var _missingIdentifier: String? {
		guard
			_account.isLinked,
			_temporaryOptions.signingOption == .default,
			let identifier = _temporaryOptions.appIdentifier ?? app.identifier,
			_bestIndex(for: identifier, onlyDevelopment: _needsDevelopment) == nil
		else {
			return nil
		}
		return identifier
	}
	
	@ViewBuilder
	private func _accountRows() -> some View {
		if let identifier = _missingIdentifier {
			switch _lookup {
			case .searching:
				HStack {
					Text(verbatim: .localized("Looking on your developer account"))
						.foregroundColor(.secondary)
					Spacer()
					ProgressView()
				}
			case .needsP12:
				Text(verbatim: _needsDevelopment
					? .localized("This app needs a Development certificate. Import one, or create one and choose that type.")
					: .localized("Your developer account is linked, but Kwill needs a .p12 from it to sign with."))
					.font(.footnote)
					.foregroundColor(.secondary)
				Button(String.localized("Import .p12"), systemImage: "square.and.arrow.down") {
					_isImportingP12 = true
				}
				Button(String.localized("Create Certificate"), systemImage: "plus") {
					_isCreatingCertificate = true
				}
			case .notFound:
				_createProfileButton(for: identifier)
			case .failed(let message):
				Text(verbatim: message)
					.font(.footnote)
					.foregroundColor(.secondary)
				Button(String.localized("Try Again"), systemImage: "arrow.clockwise") {
					_lookupCount += 1
				}
			}
		}
	}
	
	@ViewBuilder
	private func _createProfileButton(for identifier: String) -> some View {
		if let wildcard = DeveloperAccount.wildcard(for: identifier) {
			Button {
				_confirmProfile(for: wildcard)
			} label: {
				HStack {
					Label(
						String.localized("Create Profile for %@", arguments: wildcard),
						systemImage: "plus.circle"
					)
					if _isCreatingProfile {
						Spacer()
						ProgressView()
					}
				}
			}
			.disabled(_isCreatingProfile)
		}
	}
	
	@ViewBuilder
	private func _customizationProperties(for app: AppInfoPresentable) -> some View {
		NBSection(.localized("Advanced")) {
			DisclosureGroup(.localized("Modify")) {
				NavigationLink(.localized("Existing Dylibs")) {
					SigningDylibView(
						app: app,
						options: $_temporaryOptions.optional()
					)
				}
				
				NavigationLink(.localized("Frameworks & PlugIns")) {
					SigningFrameworksView(
						app: app,
						options: $_temporaryOptions.optional()
					)
				}
				#if NIGHTLY || DEBUG
					NavigationLink(.localized("Entitlements") + " (BETA)") {
						SigningEntitlementsView(
							bindingValue: $_temporaryOptions.appEntitlementsFile
						)
					}
				#endif
				NavigationLink(.localized("Tweaks")) {
					SigningTweaksView(
						options: $_temporaryOptions
					)
				}
			}
			
			NavigationLink(.localized("Properties")) {
				Form { SigningOptionsView(
					options: $_temporaryOptions,
					temporaryOptions: _optionsManager.options
				)}
				.navigationTitle(.localized("Properties"))
			}
		}
	}
	
	@ViewBuilder
	private func _infoCell<V: View>(_ title: String, desc: String?, @ViewBuilder destination: () -> V) -> some View {
		NavigationLink {
			destination()
		} label: {
			LabeledContent(title) {
				Text(desc ?? .localized("Unknown"))
			}
		}
	}
}

// MARK: - Extension: View (check)
extension SigningView {
	/// Changes with everything that could change the answer
	private var _checkID: String {
		[
			_temporaryOptions.appIdentifier ?? "",
			_selectedCert()?.uuid ?? "",
			"\(certificates.count)",
			_certificateProblem ?? "",
			_temporaryOptions.removeFiles.sorted().joined(separator: ","),
			_temporaryOptions.minimumAppRequirement.rawValue,
			"\(_temporaryOptions.signingOption)"
		].joined(separator: "|")
	}
	
	private func _runCheck() async {
		guard _temporaryOptions.signingOption == .default else {
			_check = nil
			return
		}
		if _parts == nil, let url = Storage.shared.getAppDirectory(for: app) {
			let found = await Task.detached { AppPart.all(in: url) }.value
			guard !Task.isCancelled else { return }
			_parts = found
			_info = NSDictionary(contentsOf: url.appendingPathComponent("Info.plist")) as? [String: Any] ?? [:]
		}
		guard let parts = _parts, !parts.isEmpty else { return }
		
		let removed = Set(_temporaryOptions.removeFiles)
		let original = parts.first(where: \.isMain)?.bundleID ?? ""
		let identifier = _temporaryOptions.appIdentifier ?? original
		_check = AppCheck.run(
			parts
				.filter { !removed.contains($0.path) }
				.map { $0.renamed(from: original, to: identifier) },
			info: _info,
			// one that doesn't fit the app at all has to be dealt with first
			certificate: _certificateProblem == nil ? _selectedCert() : nil,
			ignoresMinimum: _temporaryOptions.minimumAppRequirement != .default
		)
	}
	
	@ViewBuilder
	private func _checkSection() -> some View {
		if let check = _check, _selectedCert() != nil {
			NBSection(.localized("Will It Work?")) {
				if check.findings.isEmpty, _certificateProblem == nil {
					Label(.localized("Everything looks good"), systemImage: "checkmark.circle.fill")
						.foregroundColor(.green)
				}
				ForEach(check.findings) { finding in
					Label {
						VStack(alignment: .leading, spacing: 2) {
							Text(verbatim: finding.title)
							Text(verbatim: finding.detail)
								.font(.footnote)
								.foregroundColor(.secondary)
						}
					} icon: {
						_icon(for: finding.level)
					}
				}
				if !check.needsProfiles.isEmpty {
					if _account.isLinked {
						Button {
							_confirmProfiles(for: check.needsProfiles)
						} label: {
							HStack {
								Label(.localized("Set Up Profiles"), systemImage: "wand.and.stars")
								if _isCreatingProfiles {
									Spacer()
									ProgressView()
								}
							}
						}
						.disabled(_isCreatingProfiles)
					} else {
						Text(.localized("Link your developer account and Kwill can make the profiles, or add your own in Certificates."))
							.font(.footnote)
							.foregroundColor(.secondary)
					}
				}
				if !check.missingExtensions.isEmpty {
					Button(.localized("Remove These Extensions"), systemImage: "minus.circle") {
						_temporaryOptions.removeFiles += check.missingExtensions.map(\.path)
					}
				}
			}
		}
	}
	
	@ViewBuilder
	private func _icon(for level: AppCheck.Finding.Level) -> some View {
		switch level {
		case .blocker:
			Image(systemName: "xmark.octagon.fill").foregroundColor(.red)
		case .warning:
			Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.orange)
		case .note:
			Image(systemName: "info.circle.fill").foregroundColor(.secondary)
		}
	}
	
	private func _confirmProfiles(for parts: [AppPart]) {
		UIAlertController.showAlertWithCancel(
			title: String.localized("Set Up Profiles?"),
			message: String.localized("Kwill will add these to your Apple developer account, with the permissions they need:")
				+ "\n\n" + parts.map(\.bundleID).joined(separator: "\n"),
			actions: [
				UIAlertAction(title: String.localized("Set Up"), style: .default) { _ in
					_createProfiles(for: parts)
				}
			]
		)
	}
	
	private func _createProfiles(for parts: [AppPart]) {
		_isCreatingProfiles = true
		Task { @MainActor in
			defer { _isCreatingProfiles = false }
			do {
				if parts.contains(where: \.isMain) {
					// the app's own new profile is picked once it shows up in the list
					_didChooseCertificate = false
				}
				try await _account.createProfiles(for: parts, signedWith: _selectedCert())
			} catch DeveloperAccount.Failure.noCertificate, DeveloperAccount.Failure.noneOfKind(_) {
				_lookup = .needsP12
				_isCreatingCertificate = true
			} catch {
				UIAlertController.showAlertWithOk(
					title: String.localized("Couldn't Set Up the Profiles"),
					message: error.localizedDescription,
					copyable: true
				)
			}
		}
	}
}

// MARK: - Extension: View (import)
extension SigningView {
	/// Picks the certificate that covers the app, unless one was chosen by hand
	private func _selectMatchingCertificate(for identifier: String?) {
		guard
			!_didChooseCertificate,
			let identifier,
			let index = _bestIndex(for: identifier, onlyDevelopment: _needsDevelopment) ?? _bestIndex(for: identifier)
		else {
			return
		}
		_temporaryCertificate = index
	}
	
	private func _bestIndex(for identifier: String, onlyDevelopment: Bool = false) -> Int? {
		ProfileMatcher.bestIndex(in: Array(certificates), for: identifier, onlyDevelopment: onlyDevelopment)
	}
	
	private var _needsDevelopment: Bool { AppCheck.needsDevelopment(app) }
	
	/// Nil leaves the choice to Kwill
	private var _profileKind: DeveloperAccount.Kind? { _needsDevelopment ? .development : nil }
	
	/// Fills in what was used the last time this app was signed
	private func _restore(_ memory: SigningMemory) {
		_temporaryOptions = memory.options
		appIcon = memory.icon
		
		let identifier = memory.options.appIdentifier ?? app.identifier
		if
			let uuid = memory.certificateUUID,
			let index = certificates.firstIndex(where: { $0.uuid == uuid }),
			ProfileMatcher.problem(with: certificates[index], for: identifier) == nil,
			!_needsDevelopment || Storage.shared.getProvisionFileDecoded(for: certificates[index])?.isDevelopment == true
		{
			_temporaryCertificate = index
			_didChooseCertificate = true
		} else {
			_selectMatchingCertificate(for: identifier)
		}
	}
	
	/// Uses a profile that's already on the developer account, if one fits
	@MainActor
	private func _lookUpProfile() async {
		guard let identifier = _missingIdentifier else { return }
		_lookup = .searching
		
		do {
			// the identifier can still change while the screen opens
			try await Task.sleep(nanoseconds: 300_000_000)
			_didChooseCertificate = false
			let isFound = try await _account.addExistingProfile(for: identifier, kind: _profileKind)
			if isFound {
				// this ends here once the new certificate shows up and covers the app
				try await Task.sleep(nanoseconds: 2_000_000_000)
			}
			guard !Task.isCancelled else { return }
			_lookup = .notFound
		} catch DeveloperAccount.Failure.noCertificate, DeveloperAccount.Failure.noneOfKind(_) {
			_lookup = .needsP12
		} catch {
			guard !Task.isCancelled else { return }
			_lookup = .failed(error.localizedDescription)
		}
	}
	
	private func _confirmProfile(for wildcard: String) {
		UIAlertController.showAlertWithCancel(
			title: String.localized("Create a Profile for %@?", arguments: wildcard),
			message: String.localized("Your account doesn't have a profile Kwill can use for this app. Kwill will add one to your Apple developer account. It covers every app whose identifier starts the same way."),
			actions: [
				UIAlertAction(title: String.localized("Create"), style: .default) { _ in
					_createProfile(for: wildcard)
				}
			]
		)
	}
	
	private func _createProfile(for wildcard: String) {
		_isCreatingProfile = true
		Task { @MainActor in
			do {
				// the new one is picked once it shows up in the list
				_didChooseCertificate = false
				try await _account.createProfile(for: wildcard, kind: _profileKind)
				_isCreatingProfile = false
			} catch DeveloperAccount.Failure.noCertificate, DeveloperAccount.Failure.noneOfKind(_) {
				_isCreatingProfile = false
				_lookup = .needsP12
			} catch {
				_isCreatingProfile = false
				UIAlertController.showAlertWithOk(
					title: String.localized("Couldn't Create the Profile"),
					message: error.localizedDescription,
					copyable: true
				)
			}
		}
	}
	
	private func _start() {
		if _temporaryOptions.signingOption == .default {
			guard KwillReadiness.snapshotSigningReady else {
				KwillReadiness.shared.presentBlocked(requireSigning: true)
				return
			}
		} else {
			guard KwillReadiness.snapshotInstallReady else {
				KwillReadiness.shared.presentBlocked(requireInstall: true)
				return
			}
		}
		guard
			_selectedCert() != nil || _temporaryOptions.signingOption != .default
		else {
			UIAlertController.showAlertWithOk(
				title: .localized("No Certificate"),
				message: .localized("Add a certificate in Settings, Certificates, then try again."),
				isCancel: true
			)
			return
		}
		
		if let blocker = _check?.blocker {
			guard blocker.id != "encrypted" else {
				UIAlertController.showAlertWithOk(title: blocker.title, message: blocker.detail)
				return
			}
			UIAlertController.showAlertWithCancel(
				title: blocker.title,
				message: blocker.detail,
				actions: [
					UIAlertAction(title: String.localized("Sign Anyway"), style: .default) { _ in
						_sign()
					}
				]
			)
			return
		}
		let extensions = _check?.missingExtensions ?? []
		let extensionProblem: String? = extensions.isEmpty ? nil : .localized(
			"These parts need a profile of their own: %@. Set up profiles or remove them first.",
			arguments: extensions.map(\.name).joined(separator: ", ")
		)
		if let problem = _certificateProblem ?? extensionProblem {
			UIAlertController.showAlertWithCancel(
				title: String.localized("This Might Not Install"),
				message: problem,
				actions: [
					UIAlertAction(title: String.localized("Sign Anyway"), style: .default) { _ in
						_sign()
					}
				]
			)
			return
		}
		_sign()
	}
	
	private func _sign() {
		let generator = UIImpactFeedbackGenerator(style: .light)
		generator.impactOccurred()
		_isSigning = true
		
		var signedUUID: String?
		FR.signPackageFile(
			app,
			using: _temporaryOptions,
			icon: appIcon,
			certificate: _selectedCert(),
			didSign: { signedUUID = $0 }
		) { error in
			if let error {
				let ok = UIAlertAction(title: .localized("Dismiss"), style: .cancel) { _ in
					dismiss()
				}
				
				UIAlertController.showAlert(
					title: .localized("Couldn't Sign"),
					message: error.localizedDescription,
					actions: [ok]
				)
			} else {
				SigningMemory(
					options: _temporaryOptions,
					certificateUUID: _didChooseCertificate ? _selectedCert()?.uuid : nil,
					icon: appIcon
				)
				.save(identifier: app.identifier, isSigned: app.isSigned)
				
				if AppUpdater.shared.didSignByHand(importedUUID: app.uuid, signedUUID: signedUUID) {
					// the update takes care of what happens next
					dismiss()
					return
				}
				
				OriginalArchive.retire(app)
				AppUpdater.shared.dropReplacedVersions()
				
				if _temporaryOptions.post_installAppAfterSigned {
					DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
						NotificationCenter.default.post(name: Notification.Name("Feather.installApp"), object: nil)
					}
				}
				dismiss()
			}
		}
	}
}
