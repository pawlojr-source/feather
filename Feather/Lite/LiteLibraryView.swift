//
//  LiteLibraryView.swift
//  Kwill
//

import CoreData
import NimbleExtensions
import NimbleViews
import SwiftUI

/// Apps inside Kwill Lite, and the ones waiting to be installed
struct LiteLibraryView: View {
	@ObservedObject private var _apps = LiteApps.shared
	@ObservedObject private var _center = AppActivityCenter.shared
	@ObservedObject private var _storeUpdates = StoreUpdates.shared
	@State private var _isPicking = false
	@State private var _isPreparing = false
	@State private var _shownListing: StoreResult?
	@State private var _searchText = ""
	@State private var _isSearching = false
	
	@FetchRequest(
		entity: Imported.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \Imported.date, ascending: false)],
		animation: .snappy
	) private var _imported: FetchedResults<Imported>
	
	private var _installed: [LiteApp] {
		_apps.apps.filter { _matches($0.name) }
	}
	
	private var _waiting: [Imported] {
		_imported.filter { _matches($0.name ?? "") }
	}
	
	private func _matches(_ name: String) -> Bool {
		_searchText.isEmpty || name.localizedCaseInsensitiveContains(_searchText)
	}
	
	var body: some View {
		NBNavigationView(.localized("Library"), displayMode: .inline) {
			List {
				let incoming = _center.incoming(forTV: false)
				if !_waiting.isEmpty || !incoming.isEmpty {
					Section(String.localized("Ready to Install")) {
						ForEach(incoming) { IncomingRowView(activity: $0) }
						ForEach(_waiting, id: \.uuid) { app in
							_waitingRow(app)
						}
					}
				}
				if !_installed.isEmpty {
					Section(String.localized("Installed")) {
						ForEach(_installed) { app in
							_installedRow(app)
						}
					}
				}
				if _waiting.isEmpty, _installed.isEmpty, incoming.isEmpty {
					Section {
						Text(verbatim: _searchText.isEmpty
							? .localized("Tap + to import an app, or find one in Sources.")
							: .localized("No Results"))
							.foregroundColor(.secondary)
					}
				}
			}
			.refreshable {
				_apps.refresh()
				// its own task, because redrawing the list would cancel this one
				await Task { await _storeUpdates.check() }.value
			}
			.task { await _storeUpdates.checkIfDue() }
			.toolbar {
				if _isSearching {
					SearchToolbar(text: $_searchText, isSearching: $_isSearching)
				} else {
					SearchButton(isSearching: $_isSearching)
					NBToolbarButton(
						.localized("Import"),
						systemImage: "plus",
						placement: .topBarTrailing
					) {
						_isPicking = true
					}
				}
			}
			.sheet(isPresented: $_isPicking) {
				FileImporterRepresentableView(
					allowedContentTypes: [.ipa, .tipa],
					allowsMultipleSelection: true,
					onDocumentsPicked: { _import($0) }
				)
				.ignoresSafeArea()
			}
			.sheet(item: $_shownListing) { _page(of: $0) }
			.overlay {
				if _isPreparing {
					VStack(spacing: 14) {
						ProgressView()
						Text(.localized("Preparing…"))
							.font(.headline)
						Text(.localized("Kwill restarts for a moment to install it."))
							.font(.footnote)
							.foregroundColor(.secondary)
					}
					.multilineTextAlignment(.center)
					.padding(24)
					.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
				}
			}
			.disabled(_isPreparing)
		}
	}
	
	private func _page(of listing: StoreResult) -> some View {
		NBNavigationView("", displayMode: .inline) {
			StoreAppView(result: listing)
				.toolbar {
					NBToolbarButton(.localized("Close"), systemImage: "xmark", placement: .topBarLeading) {
						_shownListing = nil
					}
				}
		}
	}
	
	// MARK: Rows
	
	private func _waitingRow(_ app: Imported) -> some View {
		let current = _apps.installed(app.identifier)
		let title: String = current == nil ? .localized("Install") : .localized("Update")
		return HStack(spacing: 16) {
			FRAppIconView(app: app, size: 52)
			_labels(app.name ?? .localized("Unknown"), app.version ?? "")
			Button {
				_install(app, over: current)
			} label: {
				FRExpirationPillView(title: title, revoked: false, expiration: nil)
			}
			.buttonStyle(.borderless)
		}
		.swipeActions {
			Button(String.localized("Delete"), systemImage: "trash", role: .destructive) {
				Storage.shared.deleteApp(for: app)
			}
		}
	}
	
	private func _installedRow(_ app: LiteApp) -> some View {
		HStack(spacing: 16) {
			LiteIconView(url: app.url)
			_labels(app.name, _version(of: app))
			Button {
				_whenReady { LiteHost.run(app) }
			} label: {
				FRInstallStatusPillView(installed: true)
			}
			.buttonStyle(.borderless)
		}
		.swipeActions {
			// not a destructive one, because that hides the row before anything is confirmed
			Button(String.localized("Delete"), systemImage: "trash") {
				_delete(app)
			}
			.tint(.red)
		}
		.contextMenu {
			Button(String.localized("Open"), systemImage: "arrow.up.forward.app") {
				_whenReady { LiteHost.run(app) }
			}
			if let newer = _storeUpdates.newer(than: app.version, of: app.identifier) {
				Button(String.localized("See What's New"), systemImage: "bag") {
					_shownListing = newer
				}
			}
			Button(String.localized("Delete"), systemImage: "trash", role: .destructive) {
				_delete(app)
			}
		}
	}
	
	private func _version(of app: LiteApp) -> String {
		guard let newer = _storeUpdates.newer(than: app.version, of: app.identifier) else { return app.version }
		return app.version + " · " + String.localized("%@ is out", arguments: newer.app.version)
	}
	
	private func _labels(_ name: String, _ version: String) -> some View {
		VStack(alignment: .leading, spacing: 2) {
			Text(verbatim: name)
				.font(.headline)
				.lineLimit(1)
			Text(verbatim: version)
				.font(.subheadline)
				.foregroundColor(.secondary)
		}
		.frame(maxWidth: .infinity, alignment: .leading)
	}
	
	// MARK: Actions
	
	private func _import(_ urls: [URL]) {
		let manager = DownloadManager.shared
		for url in urls {
			guard let download = manager.startArchive(from: url, id: "FeatherManualDownload_\(UUID().uuidString)") else { continue }
			try? manager.importPackage(url: url, dl: download)
		}
	}
	
	/// Restarting cuts off anything that's still running.
	private func _whenReady(_ action: @escaping () -> Void) {
		guard LiteHost.importCertificate() else {
			UIAlertController.showAlert(
				title: .localized("Sign In First"),
				message: .localized("Kwill Lite needs your Apple Account to sign apps."),
				style: .alert,
				actions: [
					UIAlertAction(title: .localized("Set Up"), style: .default) { _ in SetupState.shared.start() },
					UIAlertAction(title: .localized("Cancel"), style: .cancel)
				]
			)
			return
		}
		guard !WorkGuard.isAnythingRunning() else {
			UIAlertController.showAlertWithOk(
				title: .localized("Kwill Is Busy"),
				message: .localized("Wait for your downloads to finish first. Kwill restarts to do this.")
			)
			return
		}
		action()
	}
	
	private func _install(_ app: Imported, over current: LiteApp?) {
		guard !AppStoreCopy.isLocked(app) else {
			UIAlertController.showAlertWithOk(
				title: .localized("Still Locked by the App Store"),
				message: .localized("App Store copies can't run inside Kwill Lite. Get this app from the App Store instead.")
			)
			return
		}
		_whenReady {
			guard let current, InstalledAppTracker.compare(app.version ?? "", to: current.version) == .older else {
				_start(app)
				return
			}
			UIAlertController.showAlert(
				title: .localized("This Is Older Than What You Have"),
				message: .localized("Going back can cause problems with the app's data."),
				style: .alert,
				actions: [
					UIAlertAction(title: .localized("Continue"), style: .default) { _ in _start(app) },
					UIAlertAction(title: .localized("Cancel"), style: .cancel)
				]
			)
		}
	}
	
	private func _start(_ app: Imported) {
		_isPreparing = true
		Task { @MainActor in
			do {
				try await LiteHost.install(app)
				// it closes here; this is for when it couldn't
				try? await Task.sleep(nanoseconds: 6_000_000_000)
				_isPreparing = false
			} catch {
				_isPreparing = false
				UIAlertController.showAlertWithOk(title: .localized("Error"), message: error.localizedDescription)
			}
		}
	}
	
	private func _delete(_ app: LiteApp) {
		UIAlertController.confirmDelete(
			title: .localized("Delete %@?", arguments: app.name),
			message: .localized("This also erases the app's data, and it can't be undone.")
		) {
			do {
				try _apps.delete(app)
			} catch {
				UIAlertController.showAlertWithOk(title: .localized("Error"), message: error.localizedDescription)
			}
		}
	}
}

private struct LiteIconView: View {
	let url: URL
	@State private var _image: UIImage?
	
	var body: some View {
		Group {
			if let _image {
				Image(uiImage: _image).appIconStyle(size: 52)
			} else {
				Image("App_Unknown").appIconStyle(size: 52)
			}
		}
		.task(id: url) {
			let url = url
			_image = await Task.detached { LiteApps.icon(at: url) }.value
		}
	}
}
