//
//  CertificatesAddView.swift
//  Feather
//
//  Created by samara on 15.04.2025.
//

import SwiftUI
import UIKit
import NimbleViews
import UniformTypeIdentifiers

// MARK: - View
struct CertificatesAddView: View {
	@Environment(\.dismiss) private var dismiss
	
	@State private var _p12URL: URL? = nil
	@State private var _provisionURL: URL? = nil
	@State private var _p12Password: String = ""
	@State private var _certificateName: String = ""
	
	@State private var _savedP12s: [SavedP12] = []
	@State private var _selectedP12ID: String = ""
	@State private var _matches: Bool?
	@State private var _passwordCorrect: Bool?
	/// Set once the password opens the certificate and the profile belongs to it
	@State private var _isVerified = false
	
	private var _passwordStatus: PasswordStatus {
		guard !_p12Password.isEmpty, _p12URL != nil, _provisionURL != nil, let correct = _passwordCorrect else { return .none }
		return correct ? .valid : .invalid(.localized("Incorrect password"))
	}
	@State private var _profile: Certificate?
	
	@State private var _isImportingP12Presenting = false
	@State private var _isImportingMobileProvisionPresenting = false
	
	var saveButtonDisabled: Bool {
		!_isVerified
	}
	
	private var _savedP12: SavedP12? {
		_savedP12s.first { $0.id == _selectedP12ID }
	}
	
	/// Changes whenever the match needs checking again
	private var _matchKey: String {
		[_selectedP12ID, _provisionURL?.path ?? "", _p12URL?.path ?? "", _p12Password].joined(separator: "|")
	}
	
	/// The saved .p12 if one is selected, otherwise the imported one
	private var _activeP12: (url: URL, password: String)? {
		if let saved = _savedP12 {
			return (saved.url, saved.password)
		}
		return _p12URL.map { ($0, _p12Password) }
	}
	
	// MARK: Body
	var body: some View {
		NBNavigationView(.localized("New Certificate"), displayMode: .inline) {
			Form {
				NBSection(.localized("Files")) {
					if !_savedP12s.isEmpty {
						Picker(.localized("Certificate File"), selection: $_selectedP12ID) {
							ForEach(_savedP12s) { saved in
								Text(verbatim: saved.name).tag(saved.id)
							}
							Text(.localized("Import a Different File")).tag("")
						}
					}
					if _savedP12 == nil {
						_importButton(.localized("Import Certificate File"), detail: _p12URL?.lastPathComponent) {
							_isImportingP12Presenting = true
						}
					}
					_importButton(
						.localized("Import Provisioning File"),
						detail: _profile?.Name ?? _provisionURL?.lastPathComponent,
						subdetail: _profile?.appIDPattern
					) {
						_isImportingMobileProvisionPresenting = true
					}
					if let matches = _matches {
						Label(
							matches
								? String.localized("Matches your certificate")
								: String.localized("This profile was made for a different certificate"),
							systemImage: matches ? "checkmark.circle.fill" : "xmark.octagon.fill"
						)
						.foregroundColor(matches ? Color.green : Color.red)
					}
				}
				if _savedP12 == nil {
					NBSection(.localized("Password")) {
						PasswordField(
							text: $_p12Password,
							placeholder: .localized("Enter Password"),
							status: _passwordStatus,
							onSubmit: {
								if _isVerified {
									_saveCertificate()
								} else {
									UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
								}
							}
						)
					} footer: {
						Text(.localized("Enter the password associated with the private key. Leave it blank if there's no password required."))
					}
				}
				
				Section {
					TextField(.localized("Nickname (Optional)"), text: $_certificateName)
				}
			}
			.toolbar {
				NBToolbarButton(role: .cancel)
				
				NBToolbarButton(
					.localized("Save"),
					style: .text,
					placement: .confirmationAction,
					isDisabled: saveButtonDisabled
				) {
					_saveCertificate()
				}
			}
			.onAppear {
				guard _savedP12s.isEmpty else { return }
				_savedP12s = SavedP12.all()
				_selectedP12ID = _savedP12s.first?.id ?? ""
			}
			.task(id: _matchKey) { await _verify() }
			.sheet(isPresented: $_isImportingP12Presenting) {
				FileImporterRepresentableView(
					allowedContentTypes: [.p12],
					onDocumentsPicked: { urls in
						guard let selectedFileURL = urls.first else { return }
						self._p12URL = selectedFileURL
					}
				)
				.ignoresSafeArea()
			}
			.sheet(isPresented: $_isImportingMobileProvisionPresenting) {
				FileImporterRepresentableView(
					allowedContentTypes: [.mobileProvision],
					onDocumentsPicked: { urls in
						guard let selectedFileURL = urls.first else { return }
						self._provisionURL = selectedFileURL
						self._profile = CertificateReader(selectedFileURL).decoded
					}
				)
				.ignoresSafeArea()
			}
		}
	}
}

// MARK: - Extension: View
extension CertificatesAddView {
	@ViewBuilder
	private func _importButton(
		_ title: String,
		detail: String?,
		subdetail: String? = nil,
		action: @escaping () -> Void
	) -> some View {
		Button {
			action()
		} label: {
			HStack {
				Text(title)
				Spacer()
				if let detail {
					VStack(alignment: .trailing, spacing: 2) {
						Text(verbatim: detail)
							.lineLimit(2)
							.multilineTextAlignment(.trailing)
						if let subdetail {
							Text(verbatim: subdetail)
								.font(.footnote)
								.lineLimit(1)
								.truncationMode(.middle)
						}
					}
					.foregroundColor(.secondary)
				}
			}
		}
		.animation(.easeInOut(duration: 0.3), value: detail != nil)
	}
}

// MARK: - Extension: View (import)
extension CertificatesAddView {
	/// Checks the password and profile a moment after either stops changing.
	@MainActor
	private func _verify() async {
		_isVerified = false
		_matches = nil
		_passwordCorrect = nil
		
		guard
			let p12 = _activeP12,
			let provisionURL = _provisionURL,
			let profile = _profile
		else {
			return
		}
		
		do {
			try await Task.sleep(nanoseconds: 250_000_000)
		} catch {
			return
		}
		
		let result = await Task.detached { () -> (opens: Bool, matches: Bool?) in
			guard FR.checkPasswordForCertificate(for: p12.url, with: p12.password, using: provisionURL) else {
				return (false, nil)
			}
			return (true, SavedP12.matches(p12: p12.url, password: p12.password, profile: profile))
		}.value
		
		guard !Task.isCancelled else { return }
		_passwordCorrect = result.opens
		_matches = result.matches
		_isVerified = result.opens && result.matches != false
	}
	
	private func _saveCertificate() {
		guard
			let p12 = _activeP12,
			let provisionURL = _provisionURL,
			FR.checkPasswordForCertificate(for: p12.url, with: p12.password, using: provisionURL)
		else {
			UIAlertController.showAlertWithOk(
				title: .localized("Bad Password"),
				message: .localized("Please check the password and try again.")
			)
			return
		}
		
		FR.handleCertificateFiles(
			p12URL: p12.url,
			provisionURL: provisionURL,
			p12Password: p12.password,
			certificateName: _certificateName
		) { error in
			if let error {
				UIAlertController.showAlertWithOk(
					title: .localized("Error"),
					message: error.localizedDescription,
					copyable: true
				)
				return
			}
			dismiss()
		}
	}
}

