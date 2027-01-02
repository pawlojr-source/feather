//
//  StoreProduct.swift
//  Kwill
//

import StoreKit
import UIKit

/// Opens Apple's own App Store page on top of Kwill. Getting, installing and updating the
/// app is all up to Apple from there.
@MainActor
final class StoreProduct: NSObject, SKStoreProductViewControllerDelegate {
	static let shared = StoreProduct()
	
	func show(_ result: StoreResult) {
		let app = result.app
		// Inside LiveContainer, Apple's page doesn't know which app is asking for it. It also
		// can't show apps that only other countries have.
		guard result.isAtHome, !LiteHost.isActive else {
			_open(app.page)
			return
		}
		let controller = SKStoreProductViewController()
		controller.delegate = self
		let page = app.page
		controller.loadProduct(withParameters: [
			SKStoreProductParameterITunesItemIdentifier: NSNumber(value: app.id)
		]) { [weak controller] isLoaded, _ in
			guard !isLoaded else { return }
			Task { @MainActor [weak controller] in
				// closed by hand in the meantime
				guard let controller, controller.presentingViewController != nil else { return }
				controller.dismiss(animated: true) {
					StoreProduct.shared._open(page)
				}
			}
		}
		UIApplication.topViewController()?.present(controller, animated: true)
	}
	
	private func _open(_ page: URL?) {
		guard let page else { return }
		UIApplication.shared.open(page)
	}
	
	nonisolated func productViewControllerDidFinish(_ viewController: SKStoreProductViewController) {
		Task { @MainActor in
			viewController.dismiss(animated: true)
		}
	}
}
