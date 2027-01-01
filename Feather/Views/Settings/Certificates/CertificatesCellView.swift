//
//  CertificateCellView.swift
//  Feather
//
//  Created by samara on 16.04.2025.
//

import SwiftUI
import NimbleViews

// MARK: - View
struct CertificatesCellView: View {
	@State var data: Certificate?
	
	@ObservedObject var cert: CertificatePair
	
	// MARK: Body
	var body: some View {
		VStack(spacing: 6) {
			NBTitleWithSubtitleView(
				title: cert.nickname ?? data?.Name ?? .localized("Unknown"),
				subtitle: _subtitle
			)
			
			_certInfoPill(data: cert)
		}
		.frame(height: 80)
		.contentTransition(.opacity)
		.frame(maxWidth: .infinity, alignment: .leading)
		.onAppear {
			withAnimation {
				data = Storage.shared.getProvisionFileDecoded(for: cert)
			}
		}
	}
}

// MARK: - Extension: View
extension CertificatesCellView {
	private var _subtitle: String {
		guard let data else { return .localized("Unknown") }
		let kind: String
		if data.isDevelopment {
			kind = .localized("Development")
		} else if data.ProvisionedDevices != nil {
			kind = .localized("Ad Hoc")
		} else {
			kind = .localized("Distribution")
		}
		return "\(kind) · \(data.AppIDName)"
	}
	
	@ViewBuilder
	private func _certInfoPill(data: CertificatePair) -> some View {
		let pillItems = _buildPills(from: data)
		HStack(spacing: 6) {
			ForEach(pillItems.indices, id: \.hashValue) { index in
				let pill = pillItems[index]
				NBPillView(
					title: pill.title,
					icon: pill.icon,
					color: pill.color,
					index: index,
					count: pillItems.count
				)
			}
		}
	}
	
	private func _buildPills(from cert: CertificatePair) -> [NBPillItem] {
		var pills: [NBPillItem] = []
		
		if cert.ppQCheck == true {
			pills.append(NBPillItem(title: .localized("Online Check"), icon: "network", color: .secondary))
		}
		
		if cert.revoked == true {
			pills.append(NBPillItem(title: .localized("Revoked"), icon: "xmark.octagon", color: .red))
		}
		
		if let info = cert.expiration?.expirationInfo() {
			pills.append(NBPillItem(
				title: info.formatted,
				icon: info.icon,
				color: info.color
			))
		}
		
		return pills
	}
}
