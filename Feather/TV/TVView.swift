//
//  TVView.swift
//  Kwill
//

import CoreData
import NimbleExtensions
import NimbleViews
import SwiftUI

/// Apple TVs, and the apps made for them
struct TVView: View {
	@ObservedObject private var _center = AppActivityCenter.shared
	@ObservedObject private var _manager = TVManager.shared
	@ObservedObject private var _account = DeveloperAccount.shared
	
	@State private var _isPairing = false
	@State private var _remoteDevice: TVDevice?
	@State private var _isPicking = false
	@State private var _isAskingForLink = false
	@State private var _link = ""
	/// An import was started here, so it's worth saying if the app isn't for Apple TV
	@State private var _isAwaitingImport = false
	
	@FetchRequest(
		entity: Imported.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \Imported.date, ascending: false)],
		animation: .snappy
	) private var _imported: FetchedResults<Imported>
	
	private var _apps: [Imported] {
		_imported.filter { TVApp.isTV($0) }
	}
	
	var body: some View {
		NBNavigationView(.localized("TV"), displayMode: .inline) {
			List {
				_devices
				if !_manager.devices.isEmpty, !_account.isLinked {
					_accountNote
				}
				_library
			}
			.toolbar {
				ToolbarItemGroup(placement: .topBarTrailing) {
					_remoteButton
					_importMenu
				}
			}
			.fullScreenCover(item: $_remoteDevice) { device in
				TVRemoteView(device: device)
			}
			.sheet(isPresented: $_isPairing) {
				TVPairView()
			}
			.sheet(isPresented: $_isPicking) {
				FileImporterRepresentableView(
					allowedContentTypes: [.ipa, .tipa],
					onDocumentsPicked: { urls in
						if let url = urls.first { _import(url) }
					}
				)
				.ignoresSafeArea()
			}
			.alert(String.localized("Import from URL"), isPresented: $_isAskingForLink) {
				TextField(String.localized("URL"), text: $_link)
					.textInputAutocapitalization(.never)
				Button(String.localized("Cancel"), role: .cancel) { _link = "" }
				Button(String.localized("OK")) {
					_download(_link)
					_link = ""
				}
			}
			.onReceive(NotificationCenter.default.publisher(for: Notification.Name("Kwill.didImportApp")).receive(on: DispatchQueue.main)) { note in
				_didImport(note.object as? String)
			}
		}
	}
	
	// MARK: Buttons
	
	@ViewBuilder
	private var _remoteButton: some View {
		let icon = Image(systemName: "av.remote")
		if _manager.devices.count > 1 {
			Menu {
				ForEach(_manager.devices) { device in
					Button(device.name, systemImage: "appletv") { _remoteDevice = device }
				}
			} label: {
				icon
			}
			.accessibilityLabel(Text(.localized("Remote")))
		} else {
			Button {
				if let device = _manager.devices.first {
					_remoteDevice = device
				} else {
					_isPairing = true
				}
			} label: {
				icon
			}
			.accessibilityLabel(Text(.localized("Remote")))
		}
	}
	
	private var _importMenu: some View {
		Menu {
			Button(.localized("Import from Files"), systemImage: "folder") {
				_isPicking = true
			}
			Button(.localized("Import from URL"), systemImage: "globe") {
				_isAskingForLink = true
			}
		} label: {
			Image(systemName: "plus")
		}
		.accessibilityLabel(Text(.localized("Import")))
	}
	
	// MARK: Apple TVs
	
	private var _devices: some View {
		Section {
			ForEach(_manager.devices) { device in
				HStack(spacing: 14) {
					Image(systemName: "appletv")
						.font(.title2)
						.foregroundColor(.accentColor)
						.frame(width: 36)
					VStack(alignment: .leading, spacing: 2) {
						Text(verbatim: device.name)
							.font(.headline)
						Text(.localized("Paired"))
							.font(.subheadline)
							.foregroundColor(.secondary)
					}
				}
				.swipeActions {
					// an install that's under way needs the pairing
					if !_manager.isWorking {
						// not a destructive one, because that hides the row before anything is confirmed
						Button(String.localized("Remove"), systemImage: "trash") {
							_remove(device)
						}
						.tint(.red)
					}
				}
			}
			Button {
				_isPairing = true
			} label: {
				Label(
					_manager.devices.isEmpty ? String.localized("Pair an Apple TV") : String.localized("Pair Another"),
					systemImage: "plus"
				)
			}
			.disabled(_manager.isWorking)
		} footer: {
			if _manager.devices.isEmpty {
				Text(.localized("Install apps on your Apple TV over Wi-Fi. You only pair once."))
			}
		}
	}
	
	private var _accountNote: some View {
		Section {
			NavigationLink {
				DeveloperAccountView()
			} label: {
				Label(.localized("Link Developer Account"), systemImage: "person.badge.key")
			}
		} footer: {
			Text(.localized("Apple TV apps need a profile of their own. Kwill makes it for you once your account is linked."))
		}
	}
	
	private func _remove(_ device: TVDevice) {
		UIAlertController.showAlert(
			title: .localized("Remove %@?", arguments: device.name),
			message: .localized("Apps on the TV stay there. You can pair again at any time."),
			style: .alert,
			actions: [
				UIAlertAction(title: .localized("Remove"), style: .destructive) { _ in
					Task { @MainActor in TVManager.shared.remove(device) }
				},
				UIAlertAction(title: .localized("Cancel"), style: .cancel)
			]
		)
	}
	
	// MARK: Apps
	
	private var _library: some View {
		let incoming = _center.incoming(forTV: true)
		return Section {
			ForEach(incoming) { IncomingRowView(activity: $0) }
			ForEach(_apps, id: \.uuid) { app in
				_row(app)
			}
			if _apps.isEmpty, incoming.isEmpty {
				Text(.localized("Tap + to import an app made for Apple TV. iPhone apps won't work on it."))
					.foregroundColor(.secondary)
			}
		} header: {
			Text(.localized("Apps"))
		}
	}
	
	private func _row(_ app: Imported) -> some View {
		let job = _manager.job?.appUUID == app.uuid ? _manager.job : nil
		return VStack(alignment: .leading, spacing: 10) {
			HStack(spacing: 14) {
				// icons for Apple TV come in layers that can't be shown here
				Image(systemName: "play.tv")
					.font(.title2)
					.foregroundColor(.accentColor)
					.frame(width: 52, height: 52)
					.background(
						RoundedRectangle(cornerRadius: 12, style: .continuous)
							.fill(Color(uiColor: .tertiarySystemFill))
					)
				VStack(alignment: .leading, spacing: 2) {
					Text(verbatim: app.name ?? .localized("Unknown"))
						.font(.headline)
						.lineLimit(1)
					Text(verbatim: _subtitle(app))
						.font(.subheadline)
						.foregroundColor(.secondary)
				}
				.frame(maxWidth: .infinity, alignment: .leading)
				if job?.isWorking != true {
					_installButton(app)
				}
			}
			if let job {
				_progress(job)
			}
		}
		.swipeActions {
			if job?.isWorking != true {
				Button(String.localized("Delete"), systemImage: "trash", role: .destructive) {
					Storage.shared.deleteApp(for: app)
				}
			}
		}
	}
	
	private func _subtitle(_ app: Imported) -> String {
		guard let installed = _manager.installed(app) else { return app.version ?? "" }
		let date = installed.end.formatted(date: .abbreviated, time: .omitted)
		return .localized("On %@ until %@", arguments: installed.deviceName, date)
	}
	
	@ViewBuilder
	private func _installButton(_ app: Imported) -> some View {
		let label = FRExpirationPillView(
			title: _manager.installed(app) == nil ? .localized("Install") : .localized("Reinstall"),
			revoked: false,
			expiration: nil
		)
		if _manager.devices.count > 1 {
			Menu {
				ForEach(_manager.devices) { device in
					Button(device.name, systemImage: "appletv") {
						_manager.install(app, on: device)
					}
				}
			} label: {
				label
			}
			.disabled(_manager.isWorking)
		} else {
			Button {
				if let device = _manager.devices.first {
					_manager.install(app, on: device)
				} else {
					_isPairing = true
				}
			} label: {
				label
			}
			.buttonStyle(.borderless)
			.disabled(_manager.isWorking)
		}
	}
	
	@ViewBuilder
	private func _progress(_ job: TVManager.Job) -> some View {
		switch job.step {
		case .working(let text):
			HStack(spacing: 8) {
				ProgressView()
				Text(verbatim: text)
			}
			.font(.footnote)
			.foregroundColor(.secondary)
		case .sending(let progress):
			_bar(.localized("Sending to %@…", arguments: job.deviceName), progress: progress)
		case .installing(let progress):
			_bar(.localized("Installing on %@…", arguments: job.deviceName), progress: progress)
		case .failed(let message):
			VStack(alignment: .leading, spacing: 8) {
				Text(verbatim: message)
					.font(.footnote)
					.foregroundColor(.red)
					.textSelection(.enabled)
				Button(String.localized("Dismiss")) {
					_manager.dismissProblem()
				}
				.font(.footnote.weight(.semibold))
				.buttonStyle(.borderless)
			}
		}
	}
	
	private func _bar(_ text: String, progress: Double) -> some View {
		VStack(alignment: .leading, spacing: 6) {
			ProgressView(value: progress)
				.tint(.accentColor)
			Text(verbatim: text + " " + String.localized("Keep Kwill open."))
				.font(.footnote)
				.foregroundColor(.secondary)
		}
	}
	
	// MARK: Importing
	
	private func _import(_ url: URL) {
		let manager = DownloadManager.shared
		guard let download = manager.startArchive(from: url, id: AppActivityCenter.tvPrefix + UUID().uuidString) else { return }
		_isAwaitingImport = true
		try? manager.importPackage(url: url, dl: download)
	}
	
	private func _download(_ text: String) {
		guard let url = URL(string: SourceLink.normalized(text)), url.host != nil else {
			UIAlertController.showAlertWithOk(
				title: .localized("That Link Doesn't Work"),
				message: .localized("Paste a link that goes straight to an .ipa file.")
			)
			return
		}
		if DownloadManager.shared.startDownload(from: url, id: AppActivityCenter.tvPrefix + UUID().uuidString) != nil {
			_isAwaitingImport = true
		}
	}
	
	private func _didImport(_ uuid: String?) {
		guard _isAwaitingImport, let uuid, let app = Storage.shared.getImported(uuid) else { return }
		_isAwaitingImport = false
		guard !TVApp.isTV(app) else { return }
		UIAlertController.showAlertWithOk(
			title: .localized("This App Isn't for Apple TV"),
			message: .localized("%@ was made for iPhone or iPad, so it's in your Library. Look for a file with tvOS in its name.", arguments: app.name ?? .localized("This App"))
		)
	}
}
