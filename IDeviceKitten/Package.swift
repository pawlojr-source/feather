// swift-tools-version: 5.9
import PackageDescription

let package = Package(
	name: "IDeviceKit",
	platforms: [
		.iOS(.v15),
		.macOS(.v12),
	],
	products: [
		.library(
			name: "IDevice",
			targets: ["IDevice"]
		),
		.library(
			name: "IDeviceSwift",
			targets: ["IDeviceSwift"]
		),
	],
	targets: [
		.binaryTarget(
			name: "IDevice",
			// built by .github/workflows/device-library.yml
			url: "https://github.com/pawlojr-source/quill/releases/download/device-library-0.1.69-1/IDevice.xcframework.zip",
			checksum: "31bd8fdeb5857ef330b96229acf91ac98741b07ba9b7e777d57a9735edf73aa9"
		),
		.target(
			name: "IDeviceSwift",
			dependencies: ["IDevice"]
		),
	]
)
