//
//  KeyboardDismissal.swift
//  Quill
//

import UIKit

enum KeyboardDismissal {
	private final class Delegate: NSObject, UIGestureRecognizerDelegate {
		@objc func tap() {
			UIApplication.shared.sendAction(
				#selector(UIResponder.resignFirstResponder),
				to: nil,
				from: nil,
				for: nil
			)
		}
		
		func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
			var view = touch.view
			while let current = view {
				if current is UITextField || current is UITextView {
					return false
				}
				view = current.superview
			}
			return true
		}
		
		func gestureRecognizer(
			_ gestureRecognizer: UIGestureRecognizer,
			shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
		) -> Bool {
			true
		}
		
		func gestureRecognizer(
			_ gestureRecognizer: UIGestureRecognizer,
			shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
		) -> Bool {
			false
		}
		
		func gestureRecognizer(
			_ gestureRecognizer: UIGestureRecognizer,
			shouldRequireFailureOf otherGestureRecognizer: UIGestureRecognizer
		) -> Bool {
			false
		}
	}
	
	private static let _delegate = Delegate()
	
	static func install() {
		DispatchQueue.main.async {
			let windows = UIApplication.shared.connectedScenes
				.compactMap { $0 as? UIWindowScene }
				.flatMap(\.windows)
			for window in windows {
				let installed = (window.gestureRecognizers ?? []).contains { $0.name == "QuillDismissKeyboard" }
				guard !installed else { continue }
				let tap = UITapGestureRecognizer(target: _delegate, action: #selector(Delegate.tap))
				tap.name = "QuillDismissKeyboard"
				tap.cancelsTouchesInView = false
				tap.delaysTouchesBegan = false
				tap.delaysTouchesEnded = false
				tap.delegate = _delegate
				window.addGestureRecognizer(tap)
			}
		}
	}
}
