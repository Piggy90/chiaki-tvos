import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI

/// Inloggen bij PlayStation met een QR-code: scannen met de telefoon, goedkeuren in de PS App.
/// Levert de PSN-account-ID af via `onSignedIn`. Teksten en statussen naar Akira (chiaki-ng op de Switch).
struct QRSignInView: View {
	let onSignedIn: (PSNQRSignIn.Account) -> Void

	@Environment(\.dismiss) private var dismiss
	@State private var phase: Phase = .preparing
	@State private var attempt = 0

	enum Phase: Equatable {
		case preparing
		case waiting(url: URL, expires: Date)
		case signingIn
		case signedIn(onlineID: String)
		case failed(String)
	}

	var body: some View {
		NavigationStack {
			HStack(alignment: .center, spacing: 60) {
				qrPanel
					.frame(width: 420, height: 420)
				VStack(alignment: .leading, spacing: 24) {
					Text("Inloggen zonder wachtwoord. Je telefoon keurt het goed.")
						.font(.headline)
					Label("Scan de code met de camera van je telefoon", systemImage: "1.circle")
					Label("Log in bij PlayStation en keur goed (of in de PS App)", systemImage: "2.circle")
					status
					actions
				}
				.frame(maxWidth: 700, alignment: .leading)
			}
			.padding(40)
			.navigationTitle("Inloggen met QR-code")
			.inlineNavigationTitle()
			.toolbar {
				ToolbarItem(placement: .cancellationAction) {
					Button("Annuleren") { dismiss() }
				}
			}
		}
		.task(id: attempt) { await run() }
	}

	@ViewBuilder
	private var qrPanel: some View {
		switch phase {
		case .waiting(let url, _):
			if let image = Self.qrImage(url.absoluteString) {
				Image(decorative: image, scale: 1)
					.interpolation(.none)
					.resizable()
					.scaledToFit()
					.padding(20)
					.background(.white, in: RoundedRectangle(cornerRadius: 16))
			}
		case .signedIn:
			Image(systemName: "checkmark.circle.fill")
				.resizable().scaledToFit().padding(80)
				.foregroundStyle(.green)
		case .failed:
			Image(systemName: "qrcode")
				.resizable().scaledToFit().padding(80)
				.foregroundStyle(.secondary)
		default:
			ProgressView()
		}
	}

	@ViewBuilder
	private var status: some View {
		switch phase {
		case .preparing:
			Text("Code ophalen bij PlayStation…").foregroundStyle(.secondary)
		case .waiting(_, let expires):
			TimelineView(.periodic(from: .now, by: 1)) { context in
				let left = max(0, Int(expires.timeIntervalSince(context.date)))
				Text("Wachten op goedkeuring op je telefoon… (nieuwe code over \(left / 60):\(String(format: "%02d", left % 60)))")
					.foregroundStyle(.secondary)
			}
		case .signingIn:
			Text("Goedgekeurd. Bezig met inloggen…").foregroundStyle(.secondary)
		case .signedIn(let onlineID):
			Text(onlineID.isEmpty ? "Ingelogd." : "Ingelogd als \(onlineID).")
				.foregroundStyle(.green)
		case .failed(let message):
			Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
		}
	}

	@ViewBuilder
	private var actions: some View {
		switch phase {
		case .failed:
			Button("Opnieuw proberen", systemImage: "arrow.clockwise") { attempt += 1 }
		case .waiting:
			Button("Nieuwe code tonen", systemImage: "arrow.clockwise") { attempt += 1 }
		case .signedIn:
			Button("Klaar") { dismiss() }
		default:
			EmptyView()
		}
	}

	private func run() async {
		phase = .preparing
		let signIn = PSNQRSignIn(deviceName: Self.deviceName)
		do {
			let account = try await signIn.run { event in
				switch event {
				case .waiting(let url, let expires): phase = .waiting(url: url, expires: expires)
				case .signingIn: phase = .signingIn
				}
			}
			onSignedIn(account)
			phase = .signedIn(onlineID: account.onlineID)
		} catch is CancellationError {
			// scherm gesloten of nieuwe code gevraagd
		} catch {
			phase = .failed(error.localizedDescription)
		}
	}

	/// De naam die Sony op de telefoon toont bij het goedkeuren
	private static var deviceName: String {
#if os(tvOS)
		"Chiaki (Apple TV)"
#elseif os(macOS)
		"Chiaki (Mac)"
#else
		"Chiaki (iPhone/iPad)"
#endif
	}

	private static func qrImage(_ text: String) -> CGImage? {
		let filter = CIFilter.qrCodeGenerator()
		filter.message = Data(text.utf8)
		filter.correctionLevel = "M"
		guard let output = filter.outputImage else { return nil }
		let scaled = output.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
		return CIContext().createCGImage(scaled, from: scaled.extent)
	}
}
