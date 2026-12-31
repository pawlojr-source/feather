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
	/// The app's name and version, when the iPhone already has exactly this one
	@State private var _installed: String?
	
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
				}
				_installed = (note.object as? String).flatMap { _installedName($0) }
				_isPresenting = true
			}
			.alert(
				_installed == nil ? String.localized("App Imported") : String.localized("Already on This iPhone"),
				isPresented: $_isPresenting
			) {
				Button(_installed == nil ? String.localized("Sign") : String.localized("Sign Again")) {
					onSign()
				}
				Button(_installed == nil ? String.localized("Later") : String.localized("Done"), role: .cancel) {}
			} message: {
				if let _installed {
					Text(verbatim: String.localized("%@ is already installed, so you don't have to sign it. Kwill keeps this copy in case you need it.", arguments: _installed))
				} else {
					Text(String.localized("Would you like to sign it now?"))
				}
			}
	}
	
	private func _installedName(_ uuid: String) -> String? {
		guard
			let app = Storage.shared.getImported(uuid),
			InstalledAppTracker.shared.relation(bundleID: app.identifier, version: app.version) == .same
		else {
			return nil
		}
		return [app.name, app.version].compactMap { $0 }.joined(separator: " ")
	}
}
