//
//  UpdateSteps.swift
//  Quill
//

import SwiftUI

/// Shows the screens an update needs, one at a time.
struct UpdateSteps: ViewModifier {
	@ObservedObject private var _updater = AppUpdater.shared
	@Binding var signing: AnyApp?
	@Binding var installing: AnyApp?
	/// Whether the Library is showing something else
	let isBusy: Bool
	
	@State private var _isVisible = false
	
	func body(content: Content) -> some View {
		content
			.onAppear {
				_isVisible = true
				_showNext()
			}
			.onDisappear {
				_isVisible = false
			}
			.onChange(of: _updater.steps) { _ in _showNext() }
			.onChange(of: _isFree) { _ in _showNext() }
			.onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
				_showNext()
			}
	}
	
	private var _isFree: Bool {
		signing == nil && installing == nil && !isBusy
	}
	
	private func _showNext() {
		Task { @MainActor in
			// lets the last screen finish closing
			try? await Task.sleep(nanoseconds: 700_000_000)
			guard
				_isVisible,
				_isFree,
				UIApplication.shared.applicationState == .active,
				let step = _updater.takeStep()
			else {
				return
			}
			
			switch step {
			case .sign(let uuid):
				if let app = Storage.shared.getImported(uuid) {
					signing = AnyApp(base: app)
				}
			case .install(let uuid):
				guard QuillReadiness.snapshotInstallReady else {
					QuillReadiness.shared.presentBlocked(requireInstall: true)
					return
				}
				if let app = Storage.shared.getSigned(uuid) {
					installing = AnyApp(base: app)
				}
			}
		}
	}
}
