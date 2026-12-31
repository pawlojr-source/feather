//
//  InstallPreview.swift
//  Feather
//
//  Created by samara on 22.04.2025.
//

import SwiftUI
import NimbleViews
import IDeviceSwift
import OSLog

// MARK: - View
struct InstallPreviewView: View {
	@Environment(\.dismiss) var dismiss

	@AppStorage("Feather.installationMethod") private var _installationMethod: Int = 0
	@AppStorage("Feather.serverMethod") private var _serverMethod: Int = 0
	@State private var _isWebviewPresenting = false
	@State private var progressTask: Task<Void, Never>?
	@State private var _stallTask: Task<Void, Never>?
	@State private var _isStalledPresenting = false
	@State private var _problems = ""
	@State private var _isProblemsPresenting = false
	@State private var _needsSetup = false
	@State private var _isSetupPresenting = false
	@State private var _failureMessage = ""
	@State private var _isFailurePresenting = false
	
	var app: AppInfoPresentable
	@StateObject var viewModel: InstallerStatusViewModel
	@StateObject var installer: ServerInstaller
	
	@State var isSharing: Bool
	
	init(app: AppInfoPresentable, isSharing: Bool = false) {
		self.app = app
		self.isSharing = isSharing
		let viewModel = InstallerStatusViewModel(isIdevice: UserDefaults.standard.integer(forKey: "Feather.installationMethod") == 1)
		self._viewModel = StateObject(wrappedValue: viewModel)
		self._installer = StateObject(wrappedValue: try! ServerInstaller(app: app, viewModel: viewModel))
	}
	
	// MARK: Body
	var body: some View {
		let cornerRadius = {
			if #available(iOS 26.0, *) {
				28.0
			} else {
				10.5
			}
		}()
		
		ZStack {
			InstallProgressView(app: app, viewModel: viewModel)
			_stallAlert()
			_problemsAlert()
			_status()
			_button()
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
		.background(Color(UIColor.secondarySystemBackground))
		.cornerRadius(cornerRadius)
		.padding()
		.sheet(isPresented: $_isWebviewPresenting) {
			SafariRepresentableView(url: installer.pageEndpoint).ignoresSafeArea()
		}
		.onReceive(viewModel.$status) { newStatus in
			_watchdog(for: newStatus)
			if case .broken(let error) = newStatus {
				_failureMessage = error.localizedDescription
				_isFailurePresenting = true
			}
			if _installationMethod == 0 {
				if case .ready = newStatus {
					installer.beginLog()
					if _serverMethod == 0, ServerInstaller.getUrl("server", ext: "crt") == nil {
						_isStalledPresenting = true
						return
					}
					if _serverMethod == 0 {
						UIApplication.shared.open(URL(string: installer.iTunesLink)!)
					} else if _serverMethod == 1 {
						_isWebviewPresenting = true
					}
				}
				
				if case .sendingPayload = newStatus, _serverMethod == 1 {
					_isWebviewPresenting = false
				}
				
				if case .installing = newStatus {
					if progressTask == nil {
						progressTask = startInstallProgressPolling(
							bundleID: app.identifier!,
							viewModel: viewModel
						)
					}
				}
				
				switch newStatus {
				case .sendingPayload, .installing, .completed:
					InstalledAppTracker.shared.clearFailure(uuid: app.uuid)
				default:
					break
				}
				
				switch newStatus {
				case .completed, .broken(_):
					InstalledAppTracker.shared.refresh()
					if case .completed = newStatus {
						installer.log.installed()
						InstalledAppTracker.shared.rememberInstalled(
							uuid: app.uuid,
							bundleID: app.identifier,
							version: app.version
						)
					}
					progressTask?.cancel()
					progressTask = nil
					#if !targetEnvironment(macCatalyst)
					BackgroundAudioManager.shared.stop()
					#endif
				default:
					break
				}
			}
		}
		.alert(.localized("Install Failed"), isPresented: $_isFailurePresenting) {
			Button(.localized("Try Again")) {
				_retry()
			}
			if let url = installer.log.fileURL {
				Button(.localized("Share Log")) {
					UIActivityViewController.show(activityItems: [url])
				}
			}
			Button(.localized("OK"), role: .cancel) {}
		} message: {
			Text(verbatim: _failureMessage)
		}
		.onAppear(perform: _install)
		
		#if !targetEnvironment(macCatalyst)
		.onAppear {
			BackgroundAudioManager.shared.start()
		}
		#endif
		
		.onDisappear {
			InstalledAppTracker.shared.refresh()
			_stallTask?.cancel()
			progressTask?.cancel()
			progressTask = nil
			
			#if !targetEnvironment(macCatalyst)
			BackgroundAudioManager.shared.stop()
			#endif
		}
	}
	
	@ViewBuilder
	private func _status() -> some View {
		Label(viewModel.statusLabel, systemImage: viewModel.statusImage)
			.padding()
			.labelStyle(.titleAndIcon)
			.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
			.animation(.smooth, value: viewModel.statusImage)
	}
	
	@ViewBuilder
	private func _button() -> some View {
		ZStack {
			if viewModel.isCompleted {
				Button {
					UIApplication.openApp(with: app.identifier ?? "")
				} label: {
					NBButton("Open", systemImage: "", style: .text)
				}
				.padding()
				.compatTransition()
			}
		}
		.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
		.animation(.easeInOut(duration: 0.3), value: viewModel.isCompleted)
	}
	
	private func _stallAlert() -> some View {
		Color.clear
			.frame(width: 0, height: 0)
			.alert(.localized("Install Hasn't Finished"), isPresented: $_isStalledPresenting) {
				Button(.localized("Try Again")) {
					_retry()
				}
				if let url = installer.log.fileURL {
					Button(.localized("Share Log")) {
						UIActivityViewController.show(activityItems: [url])
					}
				}
				if _serverMethod == 0 {
					Button(.localized("Switch to Semi Local")) {
						_serverMethod = 1
						dismiss()
					}
				}
				Button(.localized("OK"), role: .cancel) {}
			} message: {
				Text(verbatim: _stallMessage)
			}
	}
	
	private var _stallMessage: String {
		let relation = InstalledAppTracker.shared.relation(bundleID: app.identifier, version: app.version)
		let extra: String
		switch relation {
		case .unknown, .older:
			extra = " " + .localized("An older copy may already be installed. It may have been signed differently; iOS won't replace it, so it has to be deleted first, which erases its data.")
		case .same:
			extra = " " + .localized("The app may already be installed.")
		default:
			extra = ""
		}
		return installer.log.verdict + extra
	}
	
	private func _problemsAlert() -> some View {
		Color.clear
			.frame(width: 0, height: 0)
			.sheet(isPresented: $_isSetupPresenting, onDismiss: { dismiss() }) {
				NBNavigationView(.localized("Installation"), displayMode: .inline) {
					InstallationView()
						.toolbar {
							NBToolbarButton(role: .close)
						}
				}
			}
			.alert(String.localized("This Might Not Install"), isPresented: $_isProblemsPresenting) {
				if _needsSetup {
					Button(String.localized("Finish Setup")) {
						_isSetupPresenting = true
					}
				}
				Button(String.localized("Install Anyway")) {
					_package()
				}
				Button(String.localized("Cancel"), role: .cancel) {
					dismiss()
				}
			} message: {
				Text(verbatim: _problems)
			}
	}
	
	private func _watchdog(for status: InstallerStatusViewModel.InstallerStatus) {
		_stallTask?.cancel()
		let seconds: TimeInterval
		switch status {
		case .ready:
			seconds = 60
		case .sendingManifest:
			seconds = 60
		case .sendingPayload:
			let size = (try? FileManager.default.attributesOfItem(atPath: installer.packageUrl?.path ?? "")[.size] as? NSNumber)?.doubleValue ?? 0
			seconds = max(180, size / 10_000)
		case .installing:
			return
		case .completed, .broken(_):
			return
		case .none:
			seconds = 300
		}
		_stallTask = Task { @MainActor in
			try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
			guard !Task.isCancelled else { return }
			switch status {
			case .ready, .sendingManifest, .sendingPayload, .installing:
				if !_isFailedState {
					_isStalledPresenting = true
				}
			default:
				break
			}
		}
	}
	
	private var _isFailedState: Bool {
		if case .broken(_) = viewModel.status { return true }
		if case .completed = viewModel.status { return true }
		return false
	}
	
	private func _retry() {
		_isStalledPresenting = false
		_isFailurePresenting = false
		progressTask?.cancel()
		progressTask = nil
		_stallTask?.cancel()
		viewModel.status = .none
		viewModel.installProgress = 0
		_install()
	}
	
	private func _install() {
		if !isSharing, !QuillReadiness.snapshotInstallReady {
			QuillReadiness.shared.presentBlocked(requireInstall: true)
			return
		}
		guard isSharing || app.identifier != Bundle.main.bundleIdentifier! || _installationMethod == 1 else {
			UIAlertController.showAlertWithOk(
				title: .localized("Install"),
				message: .localized("You cannot update ‘%@‘ with itself, please use an alternative tool to update it.", arguments: Bundle.main.name)
			)
			return
		}
		guard !isSharing else {
			_package()
			return
		}
		
		let appURL = Storage.shared.getAppDirectory(for: app)
		let usesFullyLocal = _installationMethod == 0 && _serverMethod == 0
		Task { @MainActor in
			let (problems, needsSetup) = await Task.detached {
				InstallCheck.problems(appURL: appURL, usesFullyLocal: usesFullyLocal)
			}.value
			
			guard !problems.isEmpty else {
				_package()
				return
			}
			// the sheet has to finish opening before it can show an alert
			try? await Task.sleep(nanoseconds: 600_000_000)
			_needsSetup = needsSetup
			_problems = problems.joined(separator: "\n\n")
			_isProblemsPresenting = true
		}
	}
	
	private func _package() {
		if !isSharing, !QuillReadiness.snapshotInstallReady {
			QuillReadiness.shared.presentBlocked(requireInstall: true)
			return
		}
		Task.detached {
			do {
				let handler = await ArchiveHandler(app: app, viewModel: viewModel)
				try await handler.move()
				
				let packageUrl = try await handler.archive(compressed: isSharing)
				
				if await !isSharing {
					if await _installationMethod == 0 {
						await MainActor.run {
							installer.packageUrl = packageUrl
							viewModel.status = .ready
						}
						
						if case .installing = await viewModel.status {
							let task = await startInstallProgressPolling(
								bundleID: app.identifier!,
								viewModel: viewModel
							)

							await MainActor.run {
								progressTask = task
							}
						}
					} else if await _installationMethod == 1 {
						let handler = await InstallationProxy(viewModel: viewModel)
						try await handler.install(at: packageUrl, suspend: app.identifier == Bundle.main.bundleIdentifier!)
					}
				} else {
					let package = try await handler.moveToArchive(packageUrl)
					
					await MainActor.run {
						dismiss()
						if let package {
							UIActivityViewController.show(activityItems: [package])
						}
					}
				}
			} catch {
				await progressTask?.cancel()
				
				await MainActor.run {
					UIAlertController.showAlertWithOk(
						title: .localized("Install"),
						message: String(describing: error),
						copyable: true,
						action: {
							HeartbeatManager.shared.start(true)
							dismiss()
						}
					)
				}
			}
		}
	}
	
	private func startInstallProgressPolling(
		bundleID: String,
		viewModel: InstallerStatusViewModel
	) -> Task<Void, Never> {

		Task.detached(priority: .background) {
			var hasStarted = false
			var lastProgress = 0.0
			var lastChange = Date()

			while !Task.isCancelled {
				let rawProgress = await UIApplication.installProgress(for: bundleID) ?? 0.0

				if rawProgress > 0 {
					hasStarted = true
				}
				if abs(rawProgress - lastProgress) > 0.0001 {
					lastProgress = rawProgress
					lastChange = Date()
				}
				if Date().timeIntervalSince(lastChange) > 300, !hasStarted {
					await MainActor.run {
						viewModel.status = .broken(NSError(domain: "QuillInstall", code: 1, userInfo: [NSLocalizedDescriptionKey: String.localized("iOS didn't start installing. An older copy may already be installed. It may have been signed differently; iOS won't replace it, so it has to be deleted first, which erases its data.")]))
					}
					break
				}
				if Date().timeIntervalSince(lastChange) > 120, hasStarted, rawProgress > 0 {
					await MainActor.run {
						viewModel.status = .broken(NSError(domain: "QuillInstall", code: 2, userInfo: [NSLocalizedDescriptionKey: String.localized("Installing stopped making progress.")]))
					}
					break
				}

				let progress = await hasStarted
					? _normalizeInstallProgress(rawProgress)
					: 0.0

				Logger.misc.info("Install progress for \(bundleID): \(progress)")

				await MainActor.run {
					viewModel.installProgress = progress
				}

				if hasStarted && rawProgress == 0 {
					await MainActor.run {
						viewModel.installProgress = 1.0
						viewModel.status = .completed(.success(()))
					}
					break
				}

				try? await Task.sleep(nanoseconds: 1_000_000) // 1 ms
			}
		}
	}

	private func _normalizeInstallProgress(_ rawProgress: Double) -> Double {
		min(1.0, max(0.0, (rawProgress - 0.6) / 0.3))
	}
}
