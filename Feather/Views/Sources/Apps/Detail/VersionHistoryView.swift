//
//  VersionHistoryView.swift
//  Feather
//
//  Created by Nagata Asami on 27/7/25.
//

import SwiftUI
import AltSourceKit

// MARK: - VersionHistoryView
struct VersionHistoryView: View {
	@Environment(\.dismiss) var dismiss
	
	let sourceURL: URL?
	let source: ASRepository
	let app: ASRepository.App
	let versions: [ASRepository.App.Version]
    
	var body: some View {
		ScrollView {
			LazyVStack(spacing: 12) {
				ForEach(versions) { version in
					AppVersionInfo(
						version: version.version,
						date: version.date?.date,
						description: version.localizedDescription ?? .localized("No release notes available")
					)
					.padding(.horizontal)
					.background(Color(.systemBackground))
					.contextMenu {
						if let downloadURL = version.downloadURL {
							Button {
								_get(version, from: downloadURL)
							} label: {
								Label(version.version, systemImage: "arrow.down")
							}
                            
							Button {
								UIPasteboard.general.string = downloadURL.absoluteString
							} label: {
								Label(.localized("Copy Download URL"), systemImage: "doc.on.clipboard")
							}
						}
					}
					
					if let downloadURL = version.downloadURL {
						Button {
							_get(version, from: downloadURL)
						} label: {
							Label(.localized("Get This Version"), systemImage: "arrow.down.circle")
								.font(.subheadline)
						}
						.frame(maxWidth: .infinity, alignment: .leading)
						.padding(.horizontal)
					}
                    
					Divider().padding(.horizontal)
				}
			}
			.padding(.top, 8)
		}
	}
	
	private func _get(_ version: ASRepository.App.Version, from downloadURL: URL) {
		_ = DownloadManager.shared.startDownload(
			from: downloadURL,
			id: app.currentUniqueId,
			sourceProvenance: SourceAppProvenance(
				sourceURL: sourceURL,
				repository: source,
				app: app,
				version: version
			)
		)
		dismiss()
	}
}
