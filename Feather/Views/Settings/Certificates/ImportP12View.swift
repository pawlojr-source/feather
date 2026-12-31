//
//  ImportP12View.swift
//  Quill
//

import SwiftUI
import UIKit
import NimbleViews

// MARK: - View
/// Adds a .p12 for the linked account, without a profile.
struct ImportP12View: View {
	@Environment(\.dismiss) private var dismiss
	let onImported: () -> Void
	
	@State private var _url: URL?
	@State private var _password = ""
	@State private var _isVerified = false
	@State private var _checked = false
	@State private var _isWorking = false
	@State private var _isPicking = false
	
	private var _passwordStatus: PasswordStatus {
		guard !_password.isEmpty, _url != nil, _checked else { return .none }
		return _isVerified ? .valid : .invalid(.localized("Incorrect password"))
	}
	
	// MARK: Body
	var body: some View {
		NBNavigationView(.localized("Import .p12"), displayMode: .inline) {
			Form {
				Section {
					Button {
						_isPicking = true
					} label: {
						HStack {
							Text(verbatim: .localized("Import Certificate File"))
							Spacer()
							if let _url {
								Text(verbatim: _url.lastPathComponent)
									.foregroundColor(.secondary)
									.lineLimit(1)
									.truncationMode(.middle)
							}
						}
					}
					PasswordField(
						text: $_password,
						placeholder: .localized("Enter Password"),
						status: _passwordStatus,
						onSubmit: {
							if _isVerified {
								_import()
							} else {
								UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
							}
						}
					)
				} footer: {
					Text(verbatim: .localized("Use the .p12 your profiles were made with. Quill can then use the profiles on your account without you importing them."))
				}
			}
			.toolbar {
				NBToolbarButton(role: .cancel)
				
				NBToolbarButton(
					.localized("Save"),
					style: .text,
					placement: .confirmationAction,
					isDisabled: !_isVerified || _isWorking
				) {
					_import()
				}
			}
			.overlay {
				if _isWorking {
					ProgressView()
				}
			}
			.interactiveDismissDisabled(_isWorking)
			.task(id: "\(_url?.path ?? "")|\(_password)") {
				await _verify()
			}
			.sheet(isPresented: $_isPicking) {
				FileImporterRepresentableView(
					allowedContentTypes: [.p12],
					onDocumentsPicked: { urls in
						_url = urls.first
					}
				)
				.ignoresSafeArea()
			}
		}
	}
	
	@MainActor
	private func _verify() async {
		_isVerified = false
		_checked = false
		guard let url = _url else { return }
		let password = _password
		
		do {
			try await Task.sleep(nanoseconds: 250_000_000)
		} catch {
			return
		}
		let opens = await Task.detached {
			SavedP12.certificate(at: url, password: password) != nil
		}.value
		
		guard !Task.isCancelled else { return }
		_isVerified = opens
		_checked = true
	}
	
	private func _import() {
		guard let url = _url else { return }
		_isWorking = true
		Task { @MainActor in
			do {
				try await DeveloperAccount.shared.importP12(url, password: _password)
				_isWorking = false
				dismiss()
				onImported()
			} catch {
				_isWorking = false
				UIAlertController.showAlertWithOk(
					title: String.localized("Couldn't Import the .p12"),
					message: error.localizedDescription,
					copyable: true
				)
			}
		}
	}
}
