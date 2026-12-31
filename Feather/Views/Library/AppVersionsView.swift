//
//  AppVersionsView.swift
//  Quill
//

import AltSourceKit
import NimbleViews
import SwiftUI

/// Every version the app's source offers, to go back to an older one or pick a newer.
struct AppVersionsView: View {
	@Environment(\.dismiss) private var dismiss
	
	let app: AppInfoPresentable
	
	@State private var _listing: UpdateManager.Listing?
	@State private var _isLoading = true
	
	private var _versions: [ASRepository.App.Version] {
		(_listing?.app.versions ?? []).filter { $0.downloadURL != nil }
	}
	
	/// Sources list the newest first
	private var _currentIndex: Int? {
		guard let current = _listing?.currentVersion ?? app.version else { return nil }
		return _versions.firstIndex(where: { $0.version == current })
	}
	
	var body: some View {
		NBNavigationView(app.name ?? .localized("Versions"), displayMode: .inline) {
			List {
				if _isLoading {
					HStack {
						Spacer()
						ProgressView()
						Spacer()
					}
				} else if _versions.isEmpty {
					Text(.localized("This app's source couldn't be reached, or it doesn't list other versions."))
						.foregroundColor(.secondary)
				} else {
					Section {
						ForEach(Array(_versions.enumerated()), id: \.offset) { index, version in
							_row(version, index: index)
						}
					} footer: {
						Text(.localized("Quill signs the version you pick the way it signed this one, and installs it over it."))
					}
				}
			}
			.toolbar {
				NBToolbarButton(role: .close)
			}
		}
		.task {
			_listing = await UpdateManager.shared.listing(for: app)
			_isLoading = false
		}
	}
	
	private func _row(_ version: ASRepository.App.Version, index: Int) -> some View {
		Button {
			_choose(version, index: index)
		} label: {
			HStack {
				VStack(alignment: .leading, spacing: 2) {
					Text(verbatim: version.version)
						.foregroundColor(.primary)
					if let date = version.date?.date {
						Text(verbatim: date.formatted(date: .abbreviated, time: .omitted))
							.font(.footnote)
							.foregroundColor(.secondary)
					}
				}
				Spacer()
				if index == _currentIndex {
					Text(.localized("Current"))
						.font(.footnote)
						.foregroundColor(.secondary)
				} else {
					Image(systemName: "arrow.down.circle")
				}
			}
		}
		.disabled(index == _currentIndex)
	}
	
	private func _choose(_ version: ASRepository.App.Version, index: Int) {
		guard let current = _currentIndex, index > current else {
			_get(version)
			return
		}
		UIAlertController.showAlert(
			title: .localized("Go Back to %@?", arguments: version.version),
			message: .localized("Older versions can't always read what a newer one saved. Back up anything important in the app first."),
			style: .alert,
			actions: [
				UIAlertAction(title: .localized("Go Back"), style: .default) { _ in _get(version) },
				UIAlertAction(title: .localized("Cancel"), style: .cancel)
			]
		)
	}
	
	private func _get(_ version: ASRepository.App.Version) {
		guard let update = _listing?.update(to: version, for: app) else { return }
		dismiss()
		AppUpdater.shared.start(update, for: app)
	}
}
