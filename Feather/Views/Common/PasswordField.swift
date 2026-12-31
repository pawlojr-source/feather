//
//  PasswordField.swift
//  Quill
//

import SwiftUI
import UIKit

enum PasswordStatus: Equatable {
	case none
	case valid
	case invalid(String)
}

struct PasswordField: View {
	@Binding var text: String
	let placeholder: String
	var status: PasswordStatus = .none
	var autoFocus: Bool = false
	var onSubmit: (() -> Void)? = nil
	@State private var _isSecure = true
	
	var body: some View {
		VStack(alignment: .leading, spacing: 6) {
			PasswordTextField(text: $text, isSecure: $_isSecure, placeholder: placeholder, autoFocus: autoFocus, onSubmit: onSubmit)
				.frame(minHeight: 22)
			switch status {
			case .none:
				EmptyView()
			case .valid:
				Label(.localized("Correct"), systemImage: "checkmark.circle.fill")
					.font(.footnote)
					.foregroundColor(.green)
			case .invalid(let message):
				Label(message, systemImage: "xmark.circle.fill")
					.font(.footnote)
					.foregroundColor(.red)
			}
		}
	}
}

private struct PasswordTextField: UIViewRepresentable {
	@Binding var text: String
	@Binding var isSecure: Bool
	let placeholder: String
	let autoFocus: Bool
	let onSubmit: (() -> Void)?
	
	func makeCoordinator() -> Coordinator {
		Coordinator(self)
	}
	
	func makeUIView(context: Context) -> UITextField {
		let field = UITextField()
		field.autocapitalizationType = .none
		field.autocorrectionType = .no
		field.textContentType = .password
		field.returnKeyType = .done
		field.delegate = context.coordinator
		field.placeholder = placeholder
		field.isSecureTextEntry = isSecure
		field.addTarget(context.coordinator, action: #selector(Coordinator.editingChanged(_:)), for: .editingChanged)
		let button = UIButton(type: .system)
		button.frame = CGRect(x: 0, y: 0, width: 30, height: 30)
		button.addTarget(context.coordinator, action: #selector(Coordinator.toggle(_:)), for: .touchUpInside)
		field.rightView = button
		field.rightViewMode = .always
		context.coordinator.field = field
		context.coordinator.button = button
		context.coordinator.updateButton()
		return field
	}
	
	func updateUIView(_ field: UITextField, context: Context) {
		context.coordinator.parent = self
		if field.text != text {
			field.text = text
		}
		if field.isSecureTextEntry != isSecure {
			field.isSecureTextEntry = isSecure
		}
		field.placeholder = placeholder
		context.coordinator.updateButton()
		if autoFocus {
			let coordinator = context.coordinator
			if field.window == nil {
				DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
					coordinator.focusIfNeeded(field)
				}
			} else {
				coordinator.focusIfNeeded(field)
			}
		}
	}
	
	final class Coordinator: NSObject, UITextFieldDelegate {
		var parent: PasswordTextField
		weak var field: UITextField?
		weak var button: UIButton?
		
		init(_ parent: PasswordTextField) {
			self.parent = parent
		}
		
		@objc func editingChanged(_ field: UITextField) {
			parent.text = field.text ?? ""
		}
		
		func focusIfNeeded(_ field: UITextField) {
			guard parent.autoFocus, field.window != nil, !field.isFirstResponder else { return }
			field.becomeFirstResponder()
		}
		
		func textFieldShouldReturn(_ textField: UITextField) -> Bool {
			parent.onSubmit?()
			return false
		}
		
		@objc func toggle(_ sender: UIButton) {
			let wasFirstResponder = field?.isFirstResponder == true
			parent.isSecure.toggle()
			field?.isSecureTextEntry = parent.isSecure
			updateButton()
			if wasFirstResponder {
				field?.becomeFirstResponder()
			}
		}
		
		func updateButton() {
			button?.setImage(UIImage(systemName: parent.isSecure ? "eye" : "eye.slash"), for: .normal)
		}
	}
}
