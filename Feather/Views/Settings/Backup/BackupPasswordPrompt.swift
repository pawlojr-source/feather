//
//  BackupPasswordPrompt.swift
//  Kwill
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
			return .none
		}
		return _errorMessage.isEmpty ? .none : .invalid(_errorMessage)
	}
	
	private var _confirmationStatus: PasswordStatus {
		if _confirmation.isEmpty { return .none }
		return _confirmation == _password ? .none : .invalid(.localized("Passwords don't match."))
	}
	
	var body: some View {
		VStack(alignment: .leading, spacing: 16) {
			HStack {
				Text(title)
					.font(.headline)
				Spacer()
				Button(.localized("Cancel")) {
					dismiss()
				}
				.disabled(_isWorking)
			}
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
				Text(.localized("Kwill can't recover the password if you forget it."))
					.font(.footnote)
					.foregroundColor(.secondary)
			}
			if _isWorking {
				HStack(spacing: 8) {
					ProgressView()
					Text(.localized("Checking Password"))
						.font(.footnote)
						.foregroundColor(.secondary)
				}
			}
			Button {
				_submit()
			} label: {
				Text(needsConfirmation ? .localized("Use Password") : .localized("Unlock"))
					.frame(maxWidth: .infinity)
					.foregroundColor(KwillTheme.onTint)
			}
			.buttonStyle(.borderedProminent)
			.disabledAppearance(!_isValid)
			.disabled(!_isValid)
			Spacer(minLength: 0)
		}
		.padding(20)
		.interactiveDismissDisabled(_isWorking)
		.onChange(of: _password) { value in
			if !value.isEmpty, !_errorMessage.isEmpty {
				_errorMessage = ""
			}
		}
		.presentationDetents([.height(needsConfirmation ? 330 : 220)])
		.presentationDragIndicator(.visible)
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
