//
//  InstallLogsView.swift
//  Quill
//

import SwiftUI
import UIKit
import NimbleViews

struct InstallLogsView: View {
	@State private var _logs: [URL] = []
	
	var body: some View {
		NBList(.localized("Install Logs")) {
			if _logs.isEmpty {
				Text(.localized("No install logs yet."))
					.foregroundColor(.secondary)
			} else {
				ForEach(_logs, id: \.self) { url in
					Button {
						UIActivityViewController.show(activityItems: [url])
					} label: {
						HStack {
							Label(url.deletingPathExtension().lastPathComponent, systemImage: "doc.text")
							Spacer()
							Image(systemName: "square.and.arrow.up")
						}
					}
				}
			}
		}
		.onAppear {
			_logs = InstallLog.savedLogs()
		}
	}
}
