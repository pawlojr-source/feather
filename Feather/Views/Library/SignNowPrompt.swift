//
//  SignNowPrompt.swift
//  Kwill
//

import SwiftUI

/// Offers to sign an app as soon as it has been imported from Files.
struct SignNowPrompt: ViewModifier {
	@Binding var isAwaitingImport: Bool
	let onSign: () -> Void
	
	@State private var _isPresenting = false
	@State private var _isUpdate = false
	
	func body(content: Content) -> some View {
		content
			.onReceive(NotificationCenter.default.publisher(for: Notification.Name("Kwill.didImportApp")).receive(on: DispatchQueue.main)) { note in
				guard isAwaitingImport else { return }
				isAwaitingImport = false
				guard !OptionsManager.shared.options.autopilot_signImported else { return }
				if let uuid = note.object as? String {
					// these ask a question of their own, or don't need signing
					guard
						AppUpdater.shared.duplicate(of: uuid) == nil,
						Storage.shared.getImported(uuid).map({ ReadyToInstall.check($0) }) != true
					else { return }
					
					let relation = Storage.shared.getImported(uuid).map {
						InstalledAppTracker.shared.relation(bundleID: $0.identifier, version: $0.version)
					}
					// the iPhone already has this one, so there's nothing to sign
					guard relation != .same else { return }
					_isUpdate = relation == .newer
				}
				_isPresenting = true
			}
			.alert(_isUpdate ? String.localized("Update Imported") : String.localized("App Imported"), isPresented: $_isPresenting) {
				Button(String.localized("Sign")) {
					onSign()
				}
				Button(String.localized("Later"), role: .cancel) {}
			} message: {
				Text(_isUpdate
					? String.localized("It's newer than the version on your iPhone. Sign it now to update?")
					: String.localized("Would you like to sign it now?"))
			}
	}
}
