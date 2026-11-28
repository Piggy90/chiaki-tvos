import AVFoundation
import GameController
import SwiftUI

// tvOS-implementatie van de platform-API's die Shared/ gebruikt.
// Zelfde namen als iOS/PlatformSupport.swift en macOS/PlatformSupport.swift.

extension View {
	func numberInput() -> some View { keyboardType(.numberPad) }
	// Voor IP-adressen: .decimalPad geeft bij een Nederlandse taalinstelling een komma i.p.v. een punt
	func decimalInput() -> some View { keyboardType(.numbersAndPunctuation) }
	func plainTextInput() -> some View {
		textInputAutocapitalization(.never).autocorrectionDisabled()
	}
	func inlineNavigationTitle() -> some View { self }
	func immersiveStream() -> some View { persistentSystemOverlays(.hidden) }

	func streamPresenter<Item: Identifiable, Content: View>(
		item: Binding<Item?>, @ViewBuilder content: @escaping (Item) -> Content
	) -> some View {
		fullScreenCover(item: item, content: content)
	}
}

extension ToolbarItemPlacement {
	static var platformLeading: ToolbarItemPlacement { .automatic }
}

enum PlatformFeatures {
	/// Geen touchscherm op de Apple TV: een DualSense of DualShock is nodig.
	static let touchControls = false
}

struct TouchControlsView: View {
	init(session: StreamSession, onMenu: @escaping () -> Void) {}
	var body: some View { EmptyView() }
}

enum IdleSleep {
	static func prevent(_ enabled: Bool) {
		UIApplication.shared.isIdleTimerDisabled = enabled
	}
}

extension Notification.Name {
	/// Menu- of terugknop van de Siri Remote tijdens het streamen (StreamView opent dan het menu).
	static let chiakiRemoteMenu = Notification.Name("ChiakiRemoteMenu")
}

/// Video op tvOS, in een GCEventViewController.
///
/// Waarom: op tvOS gaan controllerknoppen standaard ook naar de focus-engine van UIKit. Rondje (B)
/// en Options gelden dan als "terug", en die sluiten het streamscherm. Met
/// controllerUserInteractionEnabled = false gaan de knoppen alleen naar GameController (en dus de
/// PS5). Om toch uit de stream te kunnen, vangen we de menuknop van de Siri Remote apart op.
struct VideoLayerView: UIViewControllerRepresentable {
	let layer: AVSampleBufferDisplayLayer

	func makeUIViewController(context: Context) -> StreamEventController {
		let vc = StreamEventController()
		vc.hosted = layer
		return vc
	}

	func updateUIViewController(_ vc: StreamEventController, context: Context) {}

	final class StreamEventController: GCEventViewController {
		var hosted: CALayer?
		private var observers: [NSObjectProtocol] = []

		override func viewDidLoad() {
			super.viewDidLoad()
			view.backgroundColor = .black
			if let hosted { view.layer.addSublayer(hosted) }
			controllerUserInteractionEnabled = false
			let center = NotificationCenter.default
			observers.append(center.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak self] _ in
				self?.attachRemotes()
			})
			attachRemotes()
		}

		deinit { observers.forEach(NotificationCenter.default.removeObserver) }

		override func viewDidLayoutSubviews() {
			super.viewDidLayoutSubviews()
			CATransaction.begin()
			CATransaction.setDisableActions(true)
			hosted?.frame = view.bounds
			CATransaction.commit()
		}

		/// Alleen de Siri Remote (micro gamepad zonder extended profiel), niet de DualSense:
		/// diens Options-knop moet gewoon naar de PS5.
		private func attachRemotes() {
			for controller in GCController.controllers() where controller.extendedGamepad == nil {
				controller.microGamepad?.buttonMenu.pressedChangedHandler = { _, _, pressed in
					if pressed { NotificationCenter.default.post(name: .chiakiRemoteMenu, object: nil) }
				}
			}
		}

		// Ook als de Siri Remote niet als GCController verschijnt: de menuknop als UIPress.
		override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
			if presses.contains(where: { $0.type == .menu }) {
				NotificationCenter.default.post(name: .chiakiRemoteMenu, object: nil)
				return
			}
			super.pressesBegan(presses, with: event)
		}
	}
}
