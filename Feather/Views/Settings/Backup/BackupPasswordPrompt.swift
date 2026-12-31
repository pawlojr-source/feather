//
//  BackupPasswordPrompt.swift
//  Quill
//

import SwiftUI
import UIKit
import NimbleViews

struct BackupPasswordPrompt: View {
	let title: String
	let needsConfirmation: Bool
	var check: ((String) async -> String?)?
	var onSuccess: (String) -> Void
	
	@Environment(\.dismiss) private var dismiss
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@State private var _password = ""
	@State private var _confirmation = ""
	@State private var _isWorking = false
	@State private var _errorMessage = ""
	@State private var _shake: CGFloat = 0
	@State private var _focusConfirmation = false
	
	private var _isValid: Bool {
		if needsConfirmation {
			return _password.count >= BackupCrypto.minimumPasswordLength && _password == _confirmation
		}
		return !_password.isEmpty && !_isWorking
	}
	
	private var _passwordStatus: PasswordStatus {
		if needsConfirmation {
			if _password.isEmpty { return .none }
			if _password.count < BackupCrypto.minimumPasswordLength {
				return .invalid(String.localized("Use at least %@ characters.", arguments: "\(BackupCrypto.minimumPasswordLength)"))
			}
			return .valid
		}
		return _errorMessage.isEmpty ? .none : .invalid(_errorMessage)
	}
	
	private var _confirmationStatus: PasswordStatus {
		if _confirmation.isEmpty { return .none }
		return _confirmation == _password ? .valid : .invalid(.localized("Passwords don't match."))
	}
	
	var body: some View {
		NBNavigationView(title, displayMode: .inline) {
			Form {
				Section {
					PasswordField(
						text: $_password,
						placeholder: .localized("Password"),
						status: _passwordStatus,
						autoFocus: true,
						onSubmit: {
							if needsConfirmation {
								_focusConfirmation = true
							} else {
								_submit()
							}
						}
					)
					.offset(x: _shake)
					if needsConfirmation {
						PasswordField(
							text: $_confirmation,
							placeholder: .localized("Confirm Password"),
							status: _confirmationStatus,
							autoFocus: _focusConfirmation,
							onSubmit: _submit
						)
						.offset(x: _shake)
					}
				} footer: {
					Text(.localized("The password encrypts the backup. Quill can't recover it if you forget it."))
				}
				
				Section {
					Button {
						_submit()
					} label: {
						HStack {
							Text(needsConfirmation ? .localized("Use Password") : .localized("Unlock"))
							if _isWorking {
								Spacer()
								ProgressView()
							}
						}
					}
					.disabledAppearance(!_isValid)
					.disabled(!_isValid)
				} footer: {
					if _isWorking {
						Text(.localized("Checking Password"))
					}
				}
			}
			.toolbar {
				NBToolbarButton(role: .cancel)
			}
			.disabled(_isWorking)
			.interactiveDismissDisabled(_isWorking)
			.onChange(of: _password) { value in
				if !value.isEmpty, !_errorMessage.isEmpty {
					_errorMessage = ""
				}
			}
		}
	}
	
	private func _submit() {
		guard _isValid else { return }
		if needsConfirmation {
			onSuccess(_password)
			dismiss()
			return
		}
		_isWorking = true
		_errorMessage = ""
		let password = _password
		Task { @MainActor in
			let error = await check?(password)
			_isWorking = false
			if let error {
				_password = ""
				_errorMessage = error
				UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
				if !reduceMotion {
					withAnimation(.linear(duration: 0.06).repeatCount(5, autoreverses: true)) {
						_shake = 10
					}
					try? await Task.sleep(nanoseconds: 350_000_000)
					_shake = 0
				}
			} else {
				onSuccess(password)
				dismiss()
			}
		}
	}
}
