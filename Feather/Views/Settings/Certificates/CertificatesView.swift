//
//  CertificatesView.swift
//  Feather
//
//  Created by samara on 15.04.2025.
//

import CoreData
import NimbleExtensions
import SwiftUI
import NimbleViews

// MARK: - View
struct CertificatesView: View {
	@AppStorage(ExpiryReminders.enabledKey) private var _expiryReminders: Bool = false
	
	@State private var _isAddingPresenting = false
	@State private var _isRenamingPresenting = false
	@State private var _isSelectedInfoPresenting: CertificatePair?
	@State private var _certToRename: CertificatePair?
	@State private var _newNickname: String = ""
	@ObservedObject private var _account = DeveloperAccount.shared
	@State private var _isRenewing = false
	@State private var _isSetupChoicePresenting = false
	@State private var _didOfferSetup = false
	@State private var _isLinkAccountPresenting = false
	@State private var _isRestoringBackup = false

	// MARK: Fetch
	@FetchRequest(
		entity: CertificatePair.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \CertificatePair.date, ascending: false)],
		animation: .snappy
	) private var _certificates: FetchedResults<CertificatePair>
	
	//
	private var _bindingSelectedCert: Binding<Int>?
	
	init(selectedCert: Binding<Int>? = nil) {
		self._bindingSelectedCert = selectedCert
	}
	
	// MARK: Body
	var body: some View {
		NBGrid {
			if _bindingSelectedCert == nil, !_certificates.isEmpty {
				_remindersToggle
			}
			ForEach(Array(_certificates.enumerated()), id: \.element.uuid) { index, cert in
				_cellButton(for: cert, at: index)
			}
		}
		.navigationTitle(.localized("Certificates"))
		.overlay {
			if _certificates.isEmpty {
				if #available(iOS 17, *) {
					ContentUnavailableView {
						Label(.localized("No Certificates"), systemImage: "questionmark.folder.fill")
					} description: {
						Text(.localized("Get started signing by importing your first certificate."))
					} actions: {
						Button {
							_isAddingPresenting = true
						} label: {
							NBButton(.localized("Import"), style: .text)
						}
					}
				}
			}
		}
		.toolbar {
			if _bindingSelectedCert == nil {
				NBToolbarButton(
					.localized("Add Certificate"),
					systemImage: "plus",
					style: .icon,
					placement: .topBarTrailing
				) {
					_isAddingPresenting = true
				}
			}
		}
		.disabled(_isRenewing)
		.overlay {
			if _isRenewing {
				ProgressView()
			}
		}
		.sheet(item: $_isSelectedInfoPresenting) { cert in
			CertificatesInfoView(cert: cert)
		}
		.sheet(isPresented: $_isAddingPresenting) {
			CertificatesAddView()
				.presentationDetents([.medium])
		}
		.sheet(isPresented: $_isLinkAccountPresenting) {
			NBNavigationView(.localized("Developer Account"), displayMode: .inline) {
				DeveloperAccountView()
					.toolbar {
						NBToolbarButton(role: .close)
					}
			}
		}
		.fullScreenCover(isPresented: $_isRestoringBackup) {
			BackupRestorePickerView()
		}
		.alert(.localized("Set Up Certificates"), isPresented: $_isSetupChoicePresenting) {
			Button(.localized("Link Developer Account")) {
				_isLinkAccountPresenting = true
			}
			Button(.localized("Add Certificate Files")) {
				_isAddingPresenting = true
			}
			Button(.localized("Restore from Backup")) {
				_isRestoringBackup = true
			}
			Button(.localized("Cancel"), role: .cancel) {}
		} message: {
			Text(.localized("Choose how you want to add a certificate."))
		}
		.onAppear {
			Task { @MainActor in
				try? await Task.sleep(nanoseconds: 300_000_000)
				guard !_didOfferSetup, _certificates.isEmpty, !_account.isLinked else { return }
				_didOfferSetup = true
				_isSetupChoicePresenting = true
			}
		}
		.alert(.localized("Change Nickname"), isPresented: $_isRenamingPresenting, presenting: _certToRename) { cert in
			TextField(.localized("Nickname"), text: $_newNickname)
			Button(.localized("Cancel"), role: .cancel) { }
			Button(.localized("OK")) {
				cert.nickname = _newNickname.isEmpty ? nil : _newNickname
				Storage.shared.saveContext()
			}
		}
	}
}

// MARK: - View extension
extension CertificatesView {
	private var _remindersToggle: some View {
		Toggle(String.localized("Expiry Reminders"), systemImage: "bell", isOn: $_expiryReminders)
			.onChange(of: _expiryReminders) { isOn in
				_updateReminders(isOn)
			}
			.padding()
			.background(
				RoundedRectangle(cornerRadius: 20)
					.fill(Color(uiColor: .quaternarySystemFill))
			)
	}
	
	private func _updateReminders(_ isOn: Bool) {
		Task { @MainActor in
			if isOn, !(await ExpiryReminders.requestPermission()) {
				_expiryReminders = false
				UIAlertController.showAlertWithOk(
					title: String.localized("Notifications Are Off"),
					message: String.localized("Allow notifications for Kwill in the Settings app, then turn this on again.")
				)
				return
			}
			ExpiryReminders.refresh()
		}
	}
	
	@ViewBuilder
	private func _cellButton(for cert: CertificatePair, at index: Int) -> some View {
		let cornerRadius = {
			if #available(iOS 26.0, *) {
				28.0
			} else {
				10.5
			}
		}()
		
		Button {
			if let _bindingSelectedCert {
				_bindingSelectedCert.wrappedValue = index
			} else {
				_isSelectedInfoPresenting = cert
			}
		} label: {
			CertificatesCellView(
				cert: cert
			)
			.padding()
			.background(
				RoundedRectangle(cornerRadius: cornerRadius)
					.fill(Color(uiColor: .quaternarySystemFill))
			)
			.overlay(
				RoundedRectangle(cornerRadius: cornerRadius)
					.strokeBorder(
						_bindingSelectedCert?.wrappedValue == index ? Color.accentColor : Color.clear,
						lineWidth: 2
					)
			)
			.contextMenu {
				_contextActions(for: cert)
				if cert.isDefault != true {
					Divider()
					_actions(for: cert)
				}
			}
			.transaction {
				$0.animation = nil
			}
		}
		.buttonStyle(.plain)
	}
	
	private func _showRevocation(_ result: Storage.Revocation) {
		let answer: (title: String, message: String) = switch result {
		case .valid:
			(.localized("Not Revoked"), .localized("Apple says this certificate is still good."))
		case .revoked:
			(.localized("Revoked"), .localized("Apple revoked this certificate. Apps signed with it won't open, so you'll need a new one."))
		case .unknown:
			(.localized("Couldn't Check"), .localized("Apple didn't give an answer. Check your internet connection and try again."))
		}
		UIAlertController.showAlertWithOk(title: answer.title, message: answer.message)
	}
	
	private func _confirmRenewal(of cert: CertificatePair) {
		UIAlertController.showAlertWithCancel(
			title: String.localized("Renew Profile?"),
			message: String.localized("Kwill will make a new profile on your developer account and add it here. The current one stays until you delete it."),
			actions: [
				UIAlertAction(title: String.localized("Renew"), style: .default) { _ in
					_renew(cert)
				}
			]
		)
	}
	
	private func _renew(_ cert: CertificatePair) {
		_isRenewing = true
		Task { @MainActor in
			do {
				try await _account.renew(cert)
				_isRenewing = false
			} catch {
				_isRenewing = false
				UIAlertController.showAlertWithOk(
					title: String.localized("Couldn't Renew"),
					message: error.localizedDescription,
					copyable: true
				)
			}
		}
	}
	
	@ViewBuilder
	private func _actions(for cert: CertificatePair) -> some View {
		Button(.localized("Delete"), systemImage: "trash", role: .destructive) {
			WorkGuard.whenIdle {
				Storage.shared.deleteCertificate(for: cert)
			}
		}
	}
	
	@ViewBuilder
	private func _contextActions(for cert: CertificatePair) -> some View {
		Button(.localized("Get Info"), systemImage: "info.circle") {
			_isSelectedInfoPresenting = cert
		}
		if let url = Storage.shared.getFile(.certificate, from: cert) {
			Button(String.localized("Share .p12"), systemImage: "square.and.arrow.up") {
				UIActivityViewController.show(activityItems: [url])
			}
		}
		Button(.localized("Change Nickname"), systemImage: "pencil") {
			_newNickname = cert.nickname ?? ""
			_certToRename = cert
			_isRenamingPresenting = true
		}
		if
			_account.isLinked,
			_bindingSelectedCert == nil,
			Storage.shared.getProvisionFileDecoded(for: cert)?.appIDPattern != nil
		{
			Button(String.localized("Renew Profile"), systemImage: "arrow.clockwise") {
				_confirmRenewal(of: cert)
			}
		}
		Divider()
		Button(.localized("Check If Revoked"), systemImage: "person.text.rectangle") {
			Storage.shared.checkRevocation(of: cert, completion: { _showRevocation($0) })
		}
	}
}
