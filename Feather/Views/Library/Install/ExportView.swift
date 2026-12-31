//
//  ExportView.swift
//  Kwill
//

import IDeviceSwift
import SwiftUI

/// Packs a signed app into an .ipa, then hands it over for sharing.
struct ExportView: View {
	@Environment(\.dismiss) private var dismiss
	
	let app: AppInfoPresentable
	/// Gets the finished file. Sharing it has to wait until this sheet is gone.
	let onFinish: (URL) -> Void
	
	@StateObject private var _viewModel = InstallerStatusViewModel(isIdevice: false)
	@State private var _failure: String?
	
	// MARK: Body
	var body: some View {
		VStack(spacing: 14) {
			if let _failure {
				Image(systemName: "exclamationmark.triangle.fill")
					.font(.title)
					.foregroundColor(.orange)
				Text(.localized("Couldn't Export"))
					.font(.headline)
				Text(verbatim: _failure)
					.font(.footnote)
					.foregroundColor(.secondary)
					.multilineTextAlignment(.center)
			} else {
				InstallProgressView(app: app, viewModel: _viewModel)
				Text(verbatim: .localized("Preparing %@…", arguments: app.name ?? String.localized("App")))
					.font(.subheadline)
					.foregroundColor(.secondary)
			}
		}
		.padding()
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		.task { await _export() }
		.onReceive(_viewModel.$packageProgress) { progress in
			// packing is all there is to do, so it fills the whole circle
			_viewModel.installProgress = progress
		}
	}
	
	@MainActor
	private func _export() async {
		do {
			let file = try await ArchiveHandler(app: app, viewModel: _viewModel).archive(compressed: true)
			guard !Task.isCancelled else {
				// the sheet was closed
				try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
				return
			}
			onFinish(file)
			dismiss()
		} catch {
			_failure = error.localizedDescription
		}
	}
}
