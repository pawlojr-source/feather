//
//  CreateCertificateView.swift
//  Quill
//

import SwiftUI
import UIKit
import NimbleViews

// MARK: - View
/// Makes a certificate on the linked account and keeps it as a .p12.
struct CreateCertificateView: View {
	@Environment(\.dismiss) private var dismiss
	let onCreated: () -> Void
	
	@State private var _kind: DeveloperAccount.Kind = .adHoc
	@State private var _password = ""
	@State private var _repeated = ""
	@State private var _isWorking = false
	@ObservedObject private var _account = DeveloperAccount.shared
	@State private var _focusRepeat = false
	
	private var _isReady: Bool {
		!_password.isEmpty && _password == _repeated && !_isWorking
	}
	
	private var _repeatStatus: PasswordStatus {
		guard !_repeated.isEmpty else { return .none }
		return _password == _repeated ? .valid : .invalid(.localized("Passwords don't match."))
	}
	
	// MARK: Body
	var body: some View {
		NBNavigationView(.localized("Create Certificate"), displayMode: .inline) {
			Form {
				if !_account.isLinked {
					Section {
						Text(.localized("Link a developer account first before creating a certificate."))
							.foregroundColor(.secondary)
					}
				}
				Section {
					Picker(String.localized("Type"), selection: $_kind) {
						ForEach(DeveloperAccount.Kind.allCases) { kind in
							Text(verbatim: kind.title).tag(kind)
						}
					}
				} footer: {
					Text(verbatim: .localized("Ad Hoc works on any registered device. Development apps also need Developer Mode turned on. Apple limits how many certificates of each type an account can have."))
				}
				
				Section {
					PasswordField(
						text: $_password,
						placeholder: .localized("Password"),
						autoFocus: true,
						onSubmit: {
							if !_password.isEmpty {
								_focusRepeat = true
							} else {
								UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
							}
						}
					)
					PasswordField(
						text: $_repeated,
						placeholder: .localized("Repeat Password"),
						status: _repeatStatus,
						autoFocus: _focusRepeat,
						onSubmit: {
							UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
						}
					)
				} footer: {
					Text(verbatim: .localized("This protects the .p12 file. Quill remembers it, but you'll need it to use the file anywhere else."))
				}
				
				Section {
					Button {
						_create()
					} label: {
						HStack {
							Text(verbatim: .localized("Create Certificate"))
							if _isWorking {
								Spacer()
								ProgressView()
							}
						}
					}
					.disabledAppearance(!_isReady)
					.disabled(!_isReady || !_account.isLinked)
				} footer: {
					Text(verbatim: .localized("This adds a certificate to your Apple developer account. Quill uses it for every profile it makes. The key is made on this device and never leaves it."))
				}
			}
			.toolbar {
				NBToolbarButton(role: .cancel)
			}
			.interactiveDismissDisabled(_isWorking)
		}
	}
	
	private func _create() {
		guard _account.isLinked else {
			UIAlertController.showAlertWithOk(
				title: .localized("Link a Developer Account"),
				message: .localized("A developer account must be linked before Quill can create a certificate.")
			)
			return
		}
		_isWorking = true
		Task { @MainActor in
			do {
				try await DeveloperAccount.shared.createCertificate(_kind, password: _password)
				_isWorking = false
				dismiss()
				onCreated()
			} catch {
				_isWorking = false
				UIAlertController.showAlertWithOk(
					title: String.localized("Couldn't Create the Certificate"),
					message: error.localizedDescription,
					copyable: true
				)
			}
		}
	}
}
