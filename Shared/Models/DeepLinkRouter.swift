import Foundation
import Observation

/// Vertaalt inkomende deep links (bijvoorbeeld vanuit de Top Shelf) naar een actie in het
/// beginscherm. De app registreert de URL-scheme `chiaki` (of `chiaki-nightly` voor de testbuild);
/// het pad bepaalt de actie. Onbekend of `open` = de app komt gewoon naar voren.
@MainActor @Observable
final class DeepLinkRouter {
	enum Intent: Equatable { case play, consoles }

	/// Nog niet-afgehandelde actie. HomeView pakt hem op en zet hem daarna terug op nil.
	var pending: Intent?

	func handle(_ url: URL) {
		switch url.host {
		case "play": pending = .play
		case "consoles": pending = .consoles
		default: break
		}
	}
}
