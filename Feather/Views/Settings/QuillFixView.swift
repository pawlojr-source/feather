//
//  QuillFixView.swift
//  Kwill
//

import SwiftUI
import NimbleViews

struct QuillFixView: View {
	let issue: QuillReadinessIssue
	@Environment(\.dismiss) private var dismiss
	
	var body: some View {
		NBNavigationView(.localized("Fix Setup"), displayMode: .inline) {
			Group {
				switch issue.fix {
				case .developerAccount:
					DeveloperAccountView()
				case .certificates:
					CertificatesView()
				case .signingOptions:
					ConfigurationView()
				case .installation:
					InstallationView()
				}
			}
			.toolbar {
				NBToolbarButton(role: .close)
			}
		}
	}
}
