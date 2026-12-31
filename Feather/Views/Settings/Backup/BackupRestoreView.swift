//
//  BackupRestoreView.swift
//  Quill
//

import SwiftUI
import NimbleViews

struct BackupRestoreView: View {
	@State private var _isRestoring = false
	
	var body: some View {
		NBList(.localized("Backup & Restore")) {
			Section {
				NavigationLink(destination: BackupCreateView()) {
					Label(.localized("Back Up"), systemImage: "square.and.arrow.up")
				}
			} header: {
				Text(.localized("Back Up"))
			} footer: {
				Text(.localized("Makes one encrypted file with your certificates, sources, settings and signing choices. Apps and the Developer Account key are optional."))
			}
			
			Section {
				Button {
					_isRestoring = true
				} label: {
					Label(.localized("Restore from Backup"), systemImage: "square.and.arrow.down")
				}
			} header: {
				Text(.localized("Restore"))
			} footer: {
				Text(.localized("Existing apps, certificates, sources and signing choices are kept. GitHub projects and signing-rule dictionaries are merged; other settings in the backup replace the current ones. Settings not in the backup are kept."))
			}
		}
		.fullScreenCover(isPresented: $_isRestoring) {
			BackupRestorePickerView()
		}
	}
}
