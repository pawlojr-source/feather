//
//  ContentView.swift
//  Feather
//
//  Created by samara on 10.04.2025.
//

import SwiftUI
import CoreData
import NimbleViews

// MARK: - View
struct LibraryView: View {
	@StateObject var downloadManager = DownloadManager.shared
	@StateObject var updateManager = UpdateManager.shared
	@ObservedObject private var _updater = AppUpdater.shared
	@ObservedObject private var _activityCenter = AppActivityCenter.shared
	@ObservedObject private var _installTracker = InstalledAppTracker.shared
	@ObservedObject private var _readiness = KwillReadiness.shared
	@ObservedObject private var _wifi = WiFiStatus.shared
	
	@State private var _selectedInfoAppPresenting: AnyApp?
	@State private var _selectedSigningAppPresenting: AnyApp?
	@State private var _exportingApp: AnyApp?
	@State private var _exportedFile: URL?
	@State private var _isImportingPresenting = false
	@State private var _isRestoringBackup = false
	@State private var _fixIssue: KwillReadinessIssue?
	@State private var _isAwaitingImport = false
	@State private var _isDownloadingPresenting = false
	@State private var _alertDownloadString: String = "" // for _isDownloadingPresenting
	@State private var _isUpdateCheckCompleteVisible = false
	
	// MARK: Selection State
	@State private var _selectedAppUUIDs: Set<String> = []
	@State private var _editMode: EditMode = .inactive
	
	@AppStorage("Kwill.libraryGrid") private var _isGrid = false
	@AppStorage("Kwill.librarySort") private var _sort: Sort = .newest
	
	@State private var _searchText = ""
	@State private var _isSearching = false
	@State private var _selectedScope: Scope = .all
	
	
	@Namespace private var _namespace
	
	private func filteredAndSortedApps<T>(from apps: FetchedResults<T>) -> [T] where T: NSManagedObject {
		apps.filter {
			_searchText.isEmpty ||
				(($0.value(forKey: "name") as? String)?.localizedCaseInsensitiveContains(_searchText) ?? false)
		}
	}
	
	private var _filteredSignedApps: [Signed] {
		// the Kwill that's running has a row of its own
		filteredAndSortedApps(from: _signedApps).filter {
			!KwillUpdate.isRunning($0.uuid) && !_updater.isIncoming($0.uuid)
		}
	}
	
	private var _filteredImportedApps: [Imported] {
		filteredAndSortedApps(from: _importedApps).filter { !_updater.isIncoming($0.uuid) && !TVApp.isTV($0) }
	}
	
	/// Kwill is always listed, so this is about everything else.
	private var _hasApps: Bool {
		_importedApps.contains { !TVApp.isTV($0) } || _signedApps.contains { !KwillUpdate.isRunning($0.uuid) }
	}
	
	@available(iOS 17, *)
	@ViewBuilder
	private var _emptyMessage: some View {
		if !_searchText.isEmpty {
			if !_showsKwill || _selectedScope == .imported {
				ContentUnavailableView.search(text: _searchText)
			}
		} else if _hasApps {
			ContentUnavailableView(String.localized("Nothing Here Yet"), systemImage: "square.grid.2x2")
		} else {
			ContentUnavailableView {
				Label(.localized("Add Your First App"), systemImage: "plus.app")
			} description: {
				Text(.localized("Import an .ipa file, or find an app in Sources."))
			} actions: {
				Menu {
					_importActions()
				} label: {
					NBButton(.localized("Import"), style: .text)
				}
				Button {
					_isRestoringBackup = true
				} label: {
					NBButton(.localized("Restore from Backup"), style: .text)
				}
			}
		}
	}
	
	private var _showsKwill: Bool {
		_searchText.isEmpty || Bundle.main.name.localizedCaseInsensitiveContains(_searchText)
	}
	
	// MARK: Fetch
	@FetchRequest(
		entity: Signed.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \Signed.date, ascending: false)],
		animation: .snappy
	) private var _signedApps: FetchedResults<Signed>
	
	@FetchRequest(
		entity: Imported.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \Imported.date, ascending: false)],
		animation: .snappy
	) private var _importedApps: FetchedResults<Imported>
	
	@FetchRequest(
		entity: AltSource.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \AltSource.name, ascending: true)],
		animation: .snappy
	) private var _sources: FetchedResults<AltSource>
	
	/// What's listed, when it isn't everything
	private var _title: String {
		_selectedScope == .all ? .localized("Library") : _selectedScope.displayName
	}
	
	private var _content: some View {
		ScrollViewReader { scroller in
			Group {
				if _isGrid {
					ScrollView {
						VStack(alignment: .leading, spacing: 28) {
							_sections()
						}
						.padding()
					}
				} else {
					NBListAdaptable {
						_sections()
					}
				}
			}
			// it may be further down than what's on screen
			.onChange(of: _activityCenter.incoming(forTV: false).last?.id) { id in
				guard let id else { return }
				Task { @MainActor in
					// the row has to be there first
					try? await Task.sleep(nanoseconds: 250_000_000)
					withAnimation { scroller.scrollTo(id) }
				}
			}
		}
	}
	
	// MARK: Body
	var body: some View {
		NBNavigationView(_title, displayMode: .inline) {
			_content
			.refreshable {
				// its own task, because redrawing the list would cancel this one
				await Task { await _checkForUpdates() }.value
			}
			.scrollDismissesKeyboard(.interactively)
			.overlay {
				if #available(iOS 17, *), _filteredSignedApps.isEmpty, _filteredImportedApps.isEmpty, _activityCenter.incoming(forTV: false).isEmpty {
					_emptyMessage
				}
			}
			.task { await StoreUpdates.shared.checkIfDue() }
			.toolbar { _toolbarContent }
			.environment(\.editMode, $_editMode)
			.modifier(WiFiBanner(isReady: _readiness.isReady))
			.safeAreaInset(edge: .top, spacing: 0) {
				if !_readiness.isReady || DownloadManager.shared.waitingImportCount > 0 {
					Button {
						if let issue = _readiness.issues.first {
							_fixIssue = issue
						} else if _readiness.isReady, DownloadManager.shared.waitingImportCount > 0 {
							DownloadManager.shared.resumeWaitingImports()
						}
					} label: {
						HStack(spacing: 10) {
							Image(systemName: (_readiness.isReady ? "tray.and.arrow.down.fill" : "exclamationmark.triangle.fill"))
								.foregroundColor(_readiness.isReady ? .accentColor : .red)
							VStack(alignment: .leading, spacing: 2) {
								Text(_readiness.isReady ? .localized("Download Waiting") : .localized("Kwill Isn't Ready"))
									.font(.subheadline.weight(.semibold))
								Text(verbatim: _readiness.isReady
									? .localized("Tap to continue the kept download.")
									: (_readiness.issues.first?.message ?? ""))
									.font(.footnote)
									.foregroundColor(.secondary)
									.lineLimit(2)
							}
							Spacer(minLength: 0)
						}
						.padding(12)
						.background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
						.padding(.horizontal)
						.padding(.vertical, 6)
					}
					.buttonStyle(.plain)
				}
			}
			.sheet(item: $_fixIssue) { issue in
				KwillFixView(issue: issue)
			}
			.sheet(item: $_selectedInfoAppPresenting) { app in
				LibraryInfoView(app: app.base)
			}
			.sheet(item: $_exportingApp, onDismiss: { _shareExportedFile() }) { app in
				ExportView(app: app.base) { _exportedFile = $0 }
					.presentationDetents([.height(200)])
					.presentationDragIndicator(.visible)
			}
			.fullScreenCover(item: $_selectedSigningAppPresenting) { app in
				SigningView(app: app.base)
					.compatNavigationTransition(id: app.base.uuid ?? "", ns: _namespace)
			}
			.fullScreenCover(isPresented: $_isRestoringBackup) {
				BackupRestorePickerView()
			}
			.sheet(isPresented: $_isImportingPresenting) {
				FileImporterRepresentableView(
					allowedContentTypes:  [.ipa, .tipa],
					allowsMultipleSelection: true,
					onDocumentsPicked: { urls in
						guard !urls.isEmpty else { return }
						guard KwillReadiness.snapshotReady else {
							KwillReadiness.shared.presentBlocked()
							return
						}
						_isAwaitingImport = urls.count == 1
						
						for url in urls {
							let id = "FeatherManualDownload_\(UUID().uuidString)"
							guard let dl = downloadManager.startArchive(from: url, id: id) else { continue }
							try? downloadManager.importPackage(url: url, dl: dl)
						}
					}
				)
				.ignoresSafeArea()
			}
			.alert(.localized("Import from URL"), isPresented: $_isDownloadingPresenting) {
				TextField(.localized("URL"), text: $_alertDownloadString)
					.textInputAutocapitalization(.never)
				Button(.localized("Cancel"), role: .cancel) {
					_alertDownloadString = ""
				}
				Button(.localized("OK")) {
					_download(_alertDownloadString)
					_alertDownloadString = ""
				}
			}
			.modifier(UpdateSteps(
				signing: $_selectedSigningAppPresenting,
				isBusy: _selectedInfoAppPresenting != nil || _isImportingPresenting || _isDownloadingPresenting
			))
			.modifier(SignNowPrompt(isAwaitingImport: $_isAwaitingImport, onSign: _signLatestImport))
			.onReceive(NotificationCenter.default.publisher(for: .kwillReadinessDidBecomeReady)) { _ in
				DownloadManager.shared.resumeWaitingImports()
			}
			.onReceive(NotificationCenter.default.publisher(for: Notification.Name("Feather.installApp"))) { _ in
				// signing just finished by hand with install after; the app's row takes it from here
				if let latest = _signedApps.first {
					InstallCoordinator.shared.startInstall(latest)
				}
			}
			.onChange(of: _editMode) { mode in
				if mode == .inactive {
					_selectedAppUUIDs.removeAll()
				}
			}
			.onChange(of: updateManager.isChecking) { isChecking in
				_handleUpdateCheckStateChange(isChecking)
			}
		}
	}
}

// MARK: - Extension: View
extension LibraryView {
	/// The app that gets the large card: the first one with an update
	private var _hero: Signed? {
		guard _searchText.isEmpty, _selectedScope == .all, !_editMode.isEditing else { return nil }
		return _sorted(_filteredSignedApps).first { app in
			guard _installTracker.isInstalled(uuid: app.uuid), let uuid = app.uuid else { return false }
			if updateManager.update(for: app) != nil || _updater.incomingActivity(for: uuid) != nil { return true }
			guard let activity = _activityCenter.activity(forAppUUID: uuid) else { return false }
			return activity.isUpdate && activity.isWorking
		}
	}
	
	@ViewBuilder
	private func _topSections(hero: Signed?) -> some View {
		if let hero {
			if _isGrid {
				_cell(hero, isHero: true)
			} else {
				Section {
					_cell(hero, isHero: true)
						.listRowSeparator(.hidden)
						.listRowBackground(Color.clear)
						.listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
				}
			}
		}
	}
	
	@ToolbarContentBuilder
	private var _toolbarContent: some ToolbarContent {
		if _isSearching {
			SearchToolbar(text: $_searchText, isSearching: $_isSearching)
		} else if _editMode.isEditing {
			NBToolbarButton(
				.localized("Done"),
				systemImage: "checkmark",
				placement: .topBarLeading
			) {
				withAnimation { _editMode = .inactive }
			}
			NBToolbarButton(
				.localized("Delete"),
				systemImage: "trash",
				placement: .topBarTrailing,
				isDisabled: _selectedAppUUIDs.isEmpty
			) {
				_bulkDeleteSelectedApps()
			}
		} else {
			ToolbarItem(placement: .topBarLeading) {
				Menu {
					_viewOptions()
				} label: {
					if updateManager.isChecking {
						ProgressView()
					} else {
						Image(systemName: _isUpdateCheckCompleteVisible ? "checkmark" : "ellipsis")
					}
				}
				.accessibilityLabel(Text(.localized("Library Options")))
			}
			SearchButton(isSearching: $_isSearching)
			NBToolbarMenu(
				.localized("Import"),
				systemImage: "plus",
				style: .icon,
				placement: .topBarTrailing
			) {
				_importActions()
			}
		}
	}
	
	@ViewBuilder
	private func _sections() -> some View {
		let hero = _hero
		_topSections(hero: hero)
		if _selectedScope != .imported {
			_section(
				.localized("Installed"),
				apps: _filteredSignedApps.filter { _installTracker.isInstalled(uuid: $0.uuid) && $0 != hero },
				imported: _selectedScope == .all ? _installedImports : [],
				includesKwill: _showsKwill
			)
			_section(
				.localized("Signed"),
				apps: _filteredSignedApps.filter { !_installTracker.isInstalled(uuid: $0.uuid) }
			)
		}
		let incoming = _activityCenter.incoming(forTV: false)
		if _selectedScope == .signed {
			// still worth seeing, whatever is being shown
			_section(.localized("Imported"), apps: [Imported](), incoming: incoming)
		} else {
			let installed = _selectedScope == .all ? Set(_installedImports.compactMap(\.uuid)) : []
			_section(.localized("Imported"), apps: _filteredImportedApps.filter { !installed.contains($0.uuid ?? "") }, incoming: incoming)
		}
	}
	
	/// Files of apps the iPhone already has, when Kwill has no signed copy of them. This
	/// happens when an app was deleted from the Library and then imported again.
	private var _installedImports: [Imported] {
		let signed = Set(
			_signedApps
				.filter { _installTracker.isInstalled(uuid: $0.uuid) }
				.compactMap { $0.identifier?.lowercased() }
		)
		return _filteredImportedApps.filter { app in
			guard
				let identifier = app.identifier?.lowercased(),
				identifier != KwillUpdate.ownID.lowercased(),
				!signed.contains(identifier)
			else {
				return false
			}
			if AppStoreCopy.isLocked(app) {
				return _installTracker.asIsRelation(bundleID: app.identifier, version: app.version) == .same
			}
			return _installTracker.relation(bundleID: app.identifier, version: app.version) == .same
		}
	}
	
	@ViewBuilder
	private func _section<T: NSManagedObject & AppInfoPresentable>(_ title: String, apps: [T], imported: [Imported] = [], incoming: [AppActivity] = [], includesKwill: Bool = false) -> some View {
		if !apps.isEmpty || !imported.isEmpty || !incoming.isEmpty || includesKwill {
			if _isGrid {
				VStack(alignment: .leading, spacing: 14) {
					Text(verbatim: title)
						.font(.title2.bold())
					LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 12)], spacing: 18) {
						if includesKwill {
							KwillCellView(isGrid: true)
						}
						ForEach(incoming) { IncomingTileView(activity: $0) }
						_cells(apps)
						_cells(imported)
					}
				}
			} else {
				NBSection(title, secondary: (apps.count + imported.count + incoming.count + (includesKwill ? 1 : 0)).description) {
					if includesKwill {
						KwillCellView()
					}
					ForEach(incoming) { IncomingRowView(activity: $0) }
					_cells(apps)
					_cells(imported)
				}
			}
		}
	}
	
	private func _cells<T: NSManagedObject & AppInfoPresentable>(_ apps: [T]) -> some View {
		ForEach(_sorted(apps), id: \.uuid) { app in
			_cell(app)
		}
	}
	
	private func _cell(_ app: AppInfoPresentable, isHero: Bool = false) -> some View {
		LibraryCellView(
			app: app,
			selectedInfoAppPresenting: $_selectedInfoAppPresenting,
			selectedSigningAppPresenting: $_selectedSigningAppPresenting,
			exportingApp: $_exportingApp,
			selectedAppUUIDs: $_selectedAppUUIDs,
			isGrid: _isGrid,
			isHero: isHero
		)
		.compatMatchedTransitionSource(id: app.uuid ?? "", ns: _namespace)
	}
	
	/// The apps arrive newest first
	private func _sorted<T: AppInfoPresentable>(_ apps: [T]) -> [T] {
		switch _sort {
		case .newest:
			return apps
		case .name:
			return apps.sorted { ($0.name ?? "").localizedCaseInsensitiveCompare($1.name ?? "") == .orderedAscending }
		case .expiring:
			let ends = apps.map { Storage.shared.getCertificate(from: $0)?.expiration ?? .distantFuture }
			return zip(apps, ends).sorted { $0.1 < $1.1 }.map(\.0)
		}
	}
	
	enum Sort: String, CaseIterable {
		case newest
		case name
		case expiring
		
		var title: String {
			switch self {
			case .newest: .localized("Newest")
			case .name: .localized("Name")
			case .expiring: .localized("Expiring Soonest")
			}
		}
	}
	
	@ViewBuilder
	private func _viewOptions() -> some View {
		Button(String.localized("Select"), systemImage: "checkmark.circle") {
			withAnimation { _editMode = .active }
		}
		Button(String.localized("Check for Updates"), systemImage: "arrow.triangle.2.circlepath") {
			Task { await _checkForUpdates() }
		}
		.disabled(updateManager.isChecking)
		Divider()
		Picker(String.localized("Show"), selection: $_selectedScope) {
			ForEach(Scope.allCases, id: \.self) { scope in
				Text(verbatim: scope.displayName).tag(scope)
			}
		}
		.pickerStyle(.menu)
		Picker(String.localized("Layout"), selection: $_isGrid) {
			Label(String.localized("List"), systemImage: "list.bullet").tag(false)
			Label(String.localized("Grid"), systemImage: "square.grid.2x2").tag(true)
		}
		.pickerStyle(.menu)
		Picker(String.localized("Sort By"), selection: $_sort) {
			ForEach(Sort.allCases, id: \.self) { sort in
				Text(verbatim: sort.title).tag(sort)
			}
		}
		.pickerStyle(.menu)
		Divider()
		Button(String.localized("Renew Apps"), systemImage: "arrow.clockwise") {
			Task { @MainActor in
				// lets the menu close first
				try? await Task.sleep(nanoseconds: 350_000_000)
				AppUpdater.shared.renewAll()
			}
		}
		.disabled(_wifi.blocksInstalls)
	}
	
	private var _archives: [URL] {
		((try? FileManager.default.contentsOfDirectory(at: FileManager.default.archives, includingPropertiesForKeys: nil)) ?? [])
			.filter { $0.pathExtension == "ipa" }
			.sorted { $0.lastPathComponent < $1.lastPathComponent }
	}
	
	/// A link to a GitHub project downloads its latest .ipa, anything else is used as it is
	private func _download(_ text: String) {
		guard KwillReadiness.snapshotReady else {
			KwillReadiness.shared.presentBlocked()
			return
		}
		Task { @MainActor in
			let link = SourceLink.normalized(text)
			var url = URL(string: link)
			if url?.pathExtension.lowercased().hasSuffix("ipa") != true, let project = GitHubSource.project(from: link) {
				do {
					url = try await GitHubSource.shared.latestDownload(for: project)
				} catch {
					UIAlertController.showAlertWithOk(title: .localized("Error"), message: error.localizedDescription)
					return
				}
			}
			if let url {
				_ = downloadManager.startDownload(from: url, id: "FeatherManualDownload_\(UUID().uuidString)")
			}
		}
	}
	
	private func _signLatestImport() {
		if let latest = _importedApps.first {
			_selectedSigningAppPresenting = AnyApp(base: latest)
		}
	}
	
	@ViewBuilder
	private func _importActions() -> some View {
		Button(.localized("Import from Files"), systemImage: "folder") {
			_isImportingPresenting = true
		}
		Button(.localized("Import from URL"), systemImage: "globe") {
			_isDownloadingPresenting = true
		}
		if !_archives.isEmpty {
			Menu(String.localized("From Archive"), systemImage: "archivebox") {
				ForEach(_archives, id: \.self) { url in
					Button(url.deletingPathExtension().lastPathComponent) {
						guard let download = downloadManager.startArchive(from: url, id: "FeatherManualDownload_\(UUID().uuidString)") else { return }
						_isAwaitingImport = true
						try? downloadManager.importPackage(url: url, dl: download)
					}
				}
			}
		}
	}
}

// MARK: - Extension: Bulk Delete
extension LibraryView {
	private func _shareExportedFile() {
		guard let file = _exportedFile else { return }
		_exportedFile = nil
		UIActivityViewController.show(activityItems: [file])
	}
	
	private func _bulkDeleteSelectedApps() {
		let selectedApps = _getAllApps().filter { app in
			guard let uuid = app.uuid else { return false }
			return _selectedAppUUIDs.contains(uuid)
		}
		
		let isAnyInUse = selectedApps.contains { WorkGuard.isUsing($0.uuid) }
		// one may have been installed since it was selected
		for app in selectedApps where !WorkGuard.isUsing(app.uuid) && !AppProtection.covers(app) {
			Storage.shared.deleteApp(for: app)
		}
		if isAnyInUse {
			WorkGuard.explainInUse()
		}
		
		_selectedAppUUIDs.removeAll()
		
		// _editMode = .inactive
	}
	
	private func _getAllApps() -> [AppInfoPresentable] {
		var allApps: [AppInfoPresentable] = []
		
		if _selectedScope == .all || _selectedScope == .signed {
			allApps.append(contentsOf: _filteredSignedApps)
		}
		
		if _selectedScope == .all || _selectedScope == .imported {
			allApps.append(contentsOf: _filteredImportedApps)
		}
		
		return allApps
	}
	
	private func _checkForUpdates() async {
		async let kwill: Void = KwillReleases.shared.check()
		async let store: Void = StoreUpdates.shared.check()
		let localApps = _signedApps.map { $0 as AppInfoPresentable } + _importedApps.map { $0 as AppInfoPresentable }
		await updateManager.checkForUpdates(
			sources: Array(_sources),
			localApps: localApps
		)
		await kwill
		await store
	}
	
	private func _handleUpdateCheckStateChange(_ isChecking: Bool) {
		if isChecking {
			_isUpdateCheckCompleteVisible = false
		} else {
			_isUpdateCheckCompleteVisible = true
			Task { @MainActor in
				try? await Task.sleep(nanoseconds: 900_000_000)
				if !updateManager.isChecking {
					_isUpdateCheckCompleteVisible = false
				}
			}
		}
	}
}

// MARK: - Extension: View (Sort)
extension LibraryView {
	enum Scope: CaseIterable {
		case all
		case signed
		case imported
		
		var displayName: String {
			switch self {
			case .all: return .localized("All")
			case .signed: return .localized("Signed")
			case .imported: return .localized("Imported")
			}
		}
	}
}
