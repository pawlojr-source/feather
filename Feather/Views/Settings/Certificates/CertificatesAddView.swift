//
//  CertificatesAddView.swift
//  Feather
//
//  Created by samara on 15.04.2025.
//

import SwiftUI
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
	
	@State private var _isImportingP12Presenting = false
	@State private var _isImportingMobileProvisionPresenting = false
	
	var saveButtonDisabled: Bool {
		_activeP12 == nil || _provisionURL == nil || _matches == false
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
						_importButton(.localized("Import Certificate File"), file: _p12URL) {
							_isImportingP12Presenting = true
						}
					}
					_importButton(.localized("Import Provisioning File"), file: _provisionURL) {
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
						SecureField(.localized("Enter Password"), text: $_p12Password)
					} footer: {
						Text(.localized("Enter the password associated with the private key. Leave it blank if theres no password required."))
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
			.onChange(of: _matchKey) { _ in _checkMatch() }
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
		file: URL?,
		action: @escaping () -> Void
	) -> some View {
		Button {
			action()
		} label: {
			HStack {
				Text(title)
				Spacer()
				if let file {
					Text(verbatim: file.lastPathComponent)
						.foregroundColor(.secondary)
						.lineLimit(1)
						.truncationMode(.middle)
				}
			}
		}
		.animation(.easeInOut(duration: 0.3), value: file != nil)
	}
}

// MARK: - Extension: View (import)
extension CertificatesAddView {
	private func _checkMatch() {
		guard
			let p12 = _activeP12,
			let provisionURL = _provisionURL,
			let profile = CertificateReader(provisionURL).decoded
		else {
			_matches = nil
			return
		}
		_matches = SavedP12.matches(p12: p12.url, password: p12.password, profile: profile)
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
		) { _ in
			dismiss()
		}
	}
}

