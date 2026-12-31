//
//  SafariWebView.swift
//  NimbleKit
//
//  Created by samara on 30.04.2025.
//

import SwiftUI
import SafariServices

public struct SafariRepresentableView: UIViewControllerRepresentable {
	public let url: URL
	/// Runs when the person closes the page
	public let onClose: (() -> Void)?
	
	public init(url: URL, onClose: (() -> Void)? = nil) {
		self.url = url
		self.onClose = onClose
	}
	
	public func makeCoordinator() -> Coordinator {
		Coordinator(onClose: onClose)
	}
	
	public func makeUIViewController(context: Context) -> SFSafariViewController {
		let controller = SFSafariViewController(url: url)
		controller.delegate = context.coordinator
		return controller
	}
	public func updateUIViewController(_ uiViewController: SFSafariViewController, context: Context) {}
	
	public final class Coordinator: NSObject, SFSafariViewControllerDelegate {
		private let _onClose: (() -> Void)?
		
		init(onClose: (() -> Void)?) {
			self._onClose = onClose
		}
		
		public func safariViewControllerDidFinish(_ controller: SFSafariViewController) {
			_onClose?()
		}
	}
}
