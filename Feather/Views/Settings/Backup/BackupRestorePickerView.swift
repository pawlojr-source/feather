//
//  BackupRestorePickerView.swift
//  Quill
//

import Foundation
import SwiftUI
import NimbleViews

struct BackupRestorePickerView: View {
	@Environment(\.dismiss) private var dismiss
	@State private var _url: URL?
	@State private var _isImporting = false
	
	var body: some View {
		NBNavigationView(.localized("Restore"), displayMode: .inline) {
			Group {
				if let url = _url {
					BackupRestorePreviewView(url: url)
				} else {
					ProgressView()
				}
			}
			.toolbar {
				NBToolbarButton(role: .close)
			}
		}
		.onAppear {
			_isImporting = true
		}
		.sheet(isPresented: $_isImporting) {
			FileImporterRepresentableView(
				allowedContentTypes: [.quillBackup],
				onDocumentsPicked: { urls in
					_url = urls.first
					_isImporting = false
				}
			)
			.ignoresSafeArea()
		}
		.onChange(of: _isImporting) { isImporting in
			if !isImporting, _url == nil {
				dismiss()
			}
		}
	}
}
