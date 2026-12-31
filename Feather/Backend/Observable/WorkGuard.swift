//
//  WorkGuard.swift
//  Kwill
//

import NimbleExtensions
import UIKit

/// Keeps things from being pulled out from under an app that's being signed or installed.
@MainActor
enum WorkGuard {
	/// Whether something is being imported, signed or installed, or is next in line.
	/// Downloads don't count, because nothing here can get in their way.
	static var isBusy: Bool {
		AppActivityCenter.shared.activities.contains { activity in
			if case .downloading = activity.stage { return false }
			return activity.isWorking
		}
	}
	
	static var isUpdatingKwill: Bool {
		AppActivityCenter.shared.activities.contains { $0.updatesKwill && $0.isWorking }
	}
	
	/// Kwill closes to update itself, which would cut any of this off.
	static func isAnythingRunning(besides id: String? = nil) -> Bool {
		AppActivityCenter.shared.activities.contains { $0.id != id && $0.isWorking }
	}
	
	/// Whether this app is the one being worked on
	static func isUsing(_ uuid: String?) -> Bool {
		guard let uuid else { return false }
		return AppUpdater.shared.busy.contains(uuid)
			|| AppActivityCenter.shared.activity(forAppUUID: uuid)?.isWorking == true
	}
	
	/// Does it now, or says why it has to wait.
	static func whenIdle(_ action: () -> Void) {
		guard isBusy else {
			action()
			return
		}
		UIAlertController.showAlertWithOk(
			title: .localized("Kwill Is Busy"),
			message: .localized("This has to wait until the apps being signed or installed are finished.")
		)
	}
	
	static func explainInUse() {
		UIAlertController.showAlertWithOk(
			title: .localized("App in Use"),
			message: .localized("Kwill is signing or installing this app. You can delete it once that's finished.")
		)
	}
	
	static func explainUpdateWaits() {
		UIAlertController.showAlertWithOk(
			title: .localized("Finish Your Other Apps First"),
			message: .localized("Kwill closes to update itself, which would cut off the apps that are still downloading, signing or installing.")
		)
	}
}
