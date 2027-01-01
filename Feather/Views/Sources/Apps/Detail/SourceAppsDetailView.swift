//
//  SourceAppsDetailView.swift
//  Feather
//
//  Created by samsam on 7/25/25.
//

import SwiftUI
import AltSourceKit
import NimbleViews
import NukeUI

// MARK: - SourceAppsDetailView
struct SourceAppsDetailView: View {
	@Environment(\.colorScheme) private var _colorScheme
	@Environment(\.accessibilityReduceMotion) private var _reduceMotion
	@State private var _tint: IconTint?
	@State private var _isIconShown = false
	@State private var _isScreenshotPreviewPresented: Bool = false
	@State private var _selectedScreenshotIndex: Int = 0
	
	let sourceURL: URL?
	let source: ASRepository
	let app: ASRepository.App
	
	var body: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: 10) {
				_top
				
				_facts
					.padding(.vertical, 10)
                
				if let screenshotURLs = app.screenshotURLs {
					NBSection(.localized("Screenshots")) {
						_screenshots(screenshotURLs: screenshotURLs)
					}
                    
					Divider()
				}
				
				if
					let currentVer = app.currentVersion,
					let whatsNewDesc = app.currentAppVersion?.localizedDescription
				{
					NBSection(.localized("What's New")) {
						AppVersionInfo(
							version: currentVer,
							date: app.currentDate?.date,
							description: whatsNewDesc
						)
						if let versions = app.versions {
							NavigationLink(
								destination: VersionHistoryView(
									sourceURL: sourceURL,
									source: source,
									app: app,
									versions: versions
								)
									.navigationTitle(.localized("Version History"))
									.navigationBarTitleDisplayMode(.large)
							) {
								Text(.localized("Version History"))
							}
						}
					}
					
					Divider()
				}
				
				if let appDesc = app.localizedDescription {
					NBSection(.localized("Description")) {
						VStack(alignment: .leading, spacing: 2) {
							ExpandableText(text: appDesc, lineLimit: 3)
						}
						.frame(maxWidth: .infinity, alignment: .leading)
					}
					
					Divider()
				}
                
				NBSection(.localized("Information")) {
					VStack(spacing: 12) {
						if let sourceName = source.name {
							_infoRow(title: .localized("Source"), value: sourceName)
						}
                        
						if let developer = app.developer {
							_infoRow(title: .localized("Developer"), value: developer)
						}
						
						if let size = app.size {
							_infoRow(title: .localized("Size"), value: size.formattedByteCount)
						}
						
						if let category = app.category {
							_infoRow(title: .localized("Category"), value: category.capitalized)
						}
						
						if let version = app.currentVersion {
							_infoRow(title: .localized("Version"), value: version)
						}
						
						if let date = app.currentDate?.date {
							_infoRow(title: .localized("Updated"), value: DateFormatter.localizedString(from: date, dateStyle: .medium, timeStyle: .none))
						}
						
						if let bundleId = app.id {
							_infoRow(title: .localized("Identifier"), value: bundleId)
						}
					}
				}
				
				if let appPermissions = app.appPermissions {
					NBSection(.localized("Permissions")) {
						Group {
							if let entitlements = appPermissions.entitlements {
								NBTitleWithSubtitleView(
									title: .localized("Entitlements"),
									subtitle: entitlements.map(\.name).joined(separator: "\n")
								)
							} else {
								Text(.localized("No Entitlements listed."))
									.font(.subheadline)
									.foregroundStyle(.secondary)
							}
							if let privacyItems = appPermissions.privacy {
								ForEach(privacyItems, id: \.self) { item in
									NBTitleWithSubtitleView(
										title: item.name,
										subtitle: item.usageDescription
									)
								}
							} else {
								Text(.localized("No Privacy Permissions listed."))
									.font(.subheadline)
									.foregroundStyle(.secondary)
							}
						}
						.padding()
						.background(
							RoundedRectangle(cornerRadius: 18, style: .continuous)
								.fill(Color(.quaternarySystemFill))
						)
					}
				}
			}
			.padding([.horizontal, .bottom])
			.padding(.top, 8)
		}
		.background(alignment: .top) {
			LinearGradient(
				colors: [(_tint ?? .gray).glow(_colorScheme), Color(.systemBackground)],
				startPoint: .top,
				endPoint: .bottom
			)
			.frame(height: 420)
			.opacity(_tint == nil ? 0 : 1)
			.animation(.easeOut(duration: 0.4), value: _tint)
			.ignoresSafeArea()
		}
		.navigationBarTitleDisplayMode(.inline)
		.task {
			if let url = app.iconURL {
				_tint = await IconTint.of(url)
			}
		}
		.toolbar {
			NBToolbarButton(
				.localized("Share"),
				systemImage: "square.and.arrow.up",
				placement: .topBarTrailing
			) {
				let sharedString = """
				\(app.currentName) - \(app.currentVersion ?? "0")
				\(app.currentDescription ?? .localized("An awesome application"))
				---
				\(source.website?.absoluteString ?? source.name ?? "")
				"""
				UIActivityViewController.show(activityItems: [sharedString])
			}
		}
		.fullScreenCover(isPresented: $_isScreenshotPreviewPresented) {
			if let screenshotURLs = app.screenshotURLs {
				ScreenshotPreviewView(
					screenshotURLs: screenshotURLs,
					initialIndex: _selectedScreenshotIndex
				)
			}
		}
	}
	
	private var _standardIcon: some View {
		Image("App_Unknown").appIconStyle(size: 128, isCircle: false)
	}
}

// MARK: - SourceAppsDetailView (Extension): Builders
extension SourceAppsDetailView {
	private var _top: some View {
		VStack(spacing: 14) {
			Group {
				if let iconURL = app.iconURL {
					LazyImage(url: iconURL) { state in
						if let image = state.image {
							image.appIconStyle(size: 128, isCircle: false)
						} else {
							_standardIcon
						}
					}
				} else {
					_standardIcon
				}
			}
			.shadow(color: .black.opacity(0.35), radius: 20, y: 12)
			.scaleEffect(_isIconShown || _reduceMotion ? 1 : 0.8)
			.onAppear {
				withAnimation(.spring(response: 0.4, dampingFraction: 0.7)) {
					_isIconShown = true
				}
			}
			
			VStack(spacing: 4) {
				Text(app.currentName)
					.font(.title.bold())
				Text(app.currentDescription ?? .localized("An awesome application"))
					.font(.callout)
					.foregroundColor(Color.primary.opacity(0.7))
			}
			.lineLimit(2)
			.multilineTextAlignment(.center)
			
			DownloadButtonView(sourceURL: sourceURL, source: source, app: app, isLarge: true)
		}
		.frame(maxWidth: .infinity)
	}
	
	// MARK: Facts
	
	private struct Fact: Identifiable {
		let title: String
		let value: String
		var id: String { title }
	}
	
	private var _facts: some View {
		HStack(spacing: 10) {
			ForEach(_factList) { fact in
				VStack(spacing: 2) {
					Text(verbatim: fact.value)
						.font(.headline)
					Text(verbatim: fact.title)
						.font(.footnote)
						.foregroundColor(.secondary)
				}
				.lineLimit(1)
				.minimumScaleFactor(0.7)
				.padding(.vertical, 12)
				.padding(.horizontal, 6)
				.frame(maxWidth: .infinity)
				.background(
					RoundedRectangle(cornerRadius: 18, style: .continuous)
						.fill(Color(.secondarySystemBackground))
				)
				.accessibilityElement(children: .combine)
			}
		}
	}
	
	private var _factList: [Fact] {
		var facts: [Fact] = []
		if let version = app.currentVersion {
			facts.append(Fact(title: .localized("Version"), value: version))
		}
		if let size = app.size {
			facts.append(Fact(title: .localized("Size"), value: size.formattedByteCount))
		}
		if let needed = app.currentAppVersion?.minOSVersion, needed.majorVersion > 0 {
			let isEnough = ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(
				majorVersion: Int(needed.majorVersion),
				minorVersion: Int(needed.minorVersion),
				patchVersion: Int(needed.patchVersion)
			))
			facts.append(Fact(
				title: isEnough ? .localized("Will It Work?") : .localized("Needed"),
				value: isEnough ? .localized("Yes") : "iOS \(needed.majorVersion).\(needed.minorVersion)"
			))
		} else if let date = app.currentDate?.date {
			facts.append(Fact(title: .localized("Updated"), value: date.formatted(.dateTime.month(.abbreviated).day())))
		}
		return facts
	}
	
	@ViewBuilder
	private func _infoRow(title: String, value: String) -> some View {
		LabeledContent(title, value: value)
		Divider()
	}
	
	@ViewBuilder
	private func _screenshots(screenshotURLs: [URL]) -> some View {
		ScrollView(.horizontal, showsIndicators: false) {
			HStack(spacing: 12) {
				ForEach(screenshotURLs.indices, id: \.self) { index in
					let url = screenshotURLs[index]
					LazyImage(url: url) { state in
						if let image = state.image {
							image
								.resizable()
								.aspectRatio(contentMode: .fit)
								.frame(
									maxWidth: UIScreen.main.bounds.width - 32,
									maxHeight: 400
								)
								.clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
								.overlay {
									RoundedRectangle(cornerRadius: 16, style: .continuous)
										.strokeBorder(.gray.opacity(0.3), lineWidth: 1)
								}
								.onTapGesture {
									_selectedScreenshotIndex = index
									_isScreenshotPreviewPresented = true
								}
						}
					}
				}
			}
			.padding(.horizontal)
			.compatScrollTargetLayout()
		}
		.compatScrollTargetBehavior()
		.padding(.horizontal, -16)
	}
}
