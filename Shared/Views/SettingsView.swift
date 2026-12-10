import SwiftUI

struct SettingsView: View {
	@Environment(AppSettings.self) private var settings
	@Environment(\.dismiss) private var dismiss

	@State private var showingQRSignIn = false
	@State private var libraryLinked = PSNMobileAuth.isSignedIn
	@AppStorage("welcomeDone") private var welcomeDone = false

	private static let bitrates = [0, 10_000, 15_000, 20_000, 25_000, 30_000]

	var body: some View {
		@Bindable var settings = settings
		NavigationStack {
			Form {
				Section("Beeld") {
					Picker("Resolutie", selection: $settings.stream.resolution) {
						ForEach(StreamSettings.Resolution.allCases) { Text($0.label).tag($0) }
					}
					Picker("Framerate", selection: $settings.stream.fps) {
						Text("30 fps").tag(30)
						Text("60 fps").tag(60)
					}
					Picker("Codec", selection: $settings.stream.codec) {
						ForEach(StreamSettings.Codec.allCases) { Text($0.label).tag($0) }
					}
					Picker("Bitrate", selection: $settings.stream.bitrate) {
						ForEach(Self.bitrates, id: \.self) { kbps in
							Text(kbps == 0 ? "Standaard" : "\(kbps / 1000) Mbps").tag(kbps)
						}
					}
				}

				Section {
					Button("Inloggen met QR-code", systemImage: "qrcode") { showingQRSignIn = true }
					TextField("base64", text: $settings.accountID)
						.font(.body.monospaced())
						.plainTextInput()
				} header: {
					Text("PSN-account-ID")
				} footer: {
					Text("Alleen nodig bij het koppelen van een nieuwe PS5.")
				}

				Section {
					if libraryLinked {
						Label("Recent gespeeld staat aan", systemImage: "checkmark.circle")
						Button("Uitloggen bij PlayStation", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
							Task {
								await PSNMobileAuth.shared.signOut()
								libraryLinked = false
							}
						}
					} else {
						Button("Inloggen voor recent gespeeld", systemImage: "qrcode") { showingQRSignIn = true }
					}
				} header: {
					Text("Beginscherm")
				} footer: {
					Text("Haalt je recent gespeelde games en hun artwork op bij PlayStation. Alleen een verversingstoken blijft op deze Apple TV bewaard.")
				}

				Section {
					Button("Welkomstscherm opnieuw tonen", systemImage: "sparkles") {
						dismiss()
						welcomeDone = false
					}
				}
			}
			.navigationTitle("Instellingen")
			.inlineNavigationTitle()
			.toolbar {
				Button("Klaar") { dismiss() }
			}
			.sheet(isPresented: $showingQRSignIn, onDismiss: { libraryLinked = PSNMobileAuth.isSignedIn }) {
				QRSignInView { account in settings.accountID = account.accountID }
			}
		}
	}
}
