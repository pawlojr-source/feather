//
//  BackupRestoreView.swift
//  Kwill
//

import SwiftUI
import NimbleViews

struct BackupRestoreView: View {
	@State private var _isRestoring = false
	@State private var _lastBackup = BackupHistory.lastText
	
	var body: some View {
		NBList(.localized("Backup & Restore")) {
			Section {
				NavigationLink(destination: BackupCreateView()) {
					Label(.localized("Back Up"), systemImage: "square.and.arrow.up")
				}
				BackupInfoRow(title: .localized("Last Backup"), value: _lastBackup)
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
				Text(.localized("You choose which apps to restore, and whether they replace the copies you already have. Certificates, sources and remembered signing choices already on this device are kept. Your GitHub projects and saved name and bundle ID rules are added to what's already here, without overwriting existing entries. Other settings from the backup replace the current ones; settings the backup doesn't include stay as they are."))
			}
		}
		.onAppear {
			_lastBackup = BackupHistory.lastText
		}
		.fullScreenCover(isPresented: $_isRestoring) {
			BackupRestorePickerView()
		}
	}
}
