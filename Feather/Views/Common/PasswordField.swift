//
//  PasswordField.swift
//  Kwill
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
		if autoFocus, !context.coordinator.didAutoFocus {
			context.coordinator.requestAutoFocus(field)
		}
	}
	
	final class Coordinator: NSObject, UITextFieldDelegate {
		var parent: PasswordTextField
		weak var field: UITextField?
		weak var button: UIButton?
		var didAutoFocus = false
		private var _isFocusScheduled = false
		
		init(_ parent: PasswordTextField) {
			self.parent = parent
		}
		
		@objc func editingChanged(_ field: UITextField) {
			parent.text = field.text ?? ""
		}
		
		func requestAutoFocus(_ field: UITextField) {
			guard parent.autoFocus, !didAutoFocus, !_isFocusScheduled else { return }
			_isFocusScheduled = true
			_attemptAutoFocus(field, attempt: 0)
		}
		
		private func _attemptAutoFocus(_ field: UITextField, attempt: Int) {
			guard !didAutoFocus else {
				_isFocusScheduled = false
				return
			}
			guard field.window != nil else {
				if attempt < 6 {
					DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self, weak field] in
						guard let self, let field else { return }
						self._attemptAutoFocus(field, attempt: attempt + 1)
					}
				} else {
					_isFocusScheduled = false
				}
				return
			}
			didAutoFocus = true
			_isFocusScheduled = false
			field.becomeFirstResponder()
		}
		
		func textFieldShouldReturn(_ textField: UITextField) -> Bool {
			if let onSubmit = parent.onSubmit {
				onSubmit()
				return false
			}
			textField.resignFirstResponder()
			return true
		}
		
		@objc func toggle(_ sender: UIButton) {
			guard let field else { return }
			let wasFirstResponder = field.isFirstResponder
			let startOffset = field.selectedTextRange.map {
				field.offset(from: field.beginningOfDocument, to: $0.start)
			}
			let endOffset = field.selectedTextRange.map {
				field.offset(from: field.beginningOfDocument, to: $0.end)
			}
			parent.isSecure.toggle()
			field.isSecureTextEntry = parent.isSecure
			if wasFirstResponder, !field.isFirstResponder {
				field.becomeFirstResponder()
			}
			if
				let startOffset,
				let endOffset,
				let start = field.position(from: field.beginningOfDocument, offset: startOffset),
				let end = field.position(from: field.beginningOfDocument, offset: endOffset)
			{
				field.selectedTextRange = field.textRange(from: start, to: end)
			}
			updateButton()
		}
		
		func updateButton() {
			button?.setImage(UIImage(systemName: parent.isSecure ? "eye" : "eye.slash"), for: .normal)
		}
	}
}
