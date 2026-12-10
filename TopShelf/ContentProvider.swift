import TVServices

/// Dynamische Top Shelf op het Apple TV-beginscherm: een banner met een snelstart.
/// Tik erop en de app opent via een deep link (`chiaki…://play`) en wekt/streamt de PlayStation.
///
/// v1 is bewust statisch: de rijke variant (live "Recent gespeeld") vereist gedeelde data met de
/// app via een App Group, en dat kan een gratis Apple ID bij sideloaden niet. Daarom hier geen
/// App Group — zodat de extensie meegetekend wordt en installeren blijft werken.
final class ContentProvider: TVTopShelfContentProvider {
	override func loadTopShelfContent(completionHandler: @escaping (TVTopShelfContent?) -> Void) {
		// De URL-scheme verschilt per variant (chiaki / chiaki-nightly), meegegeven via Info.plist,
		// zodat de nightly-Top-Shelf de nightly-app opent en niet de stabiele.
		let scheme = (Bundle.main.object(forInfoDictionaryKey: "AppURLScheme") as? String) ?? "chiaki"
		let play = URL(string: "\(scheme)://play").map(TVTopShelfAction.init)
		let open = URL(string: "\(scheme)://open").map(TVTopShelfAction.init)

		let item = TVTopShelfCarouselItem(identifier: "chiaki-play")
		item.summary = "Verbind met je PlayStation en speel via Remote Play."
		item.displayAction = open
		item.playAction = play
		// Een carousel-item heeft een vaste (brede) beeldvorm; geen imageShape zoals sectioned items.
		if let image = Bundle.main.url(forResource: "topshelf", withExtension: "png") {
			item.setImageURL(image, for: .screenScale1x)
			item.setImageURL(image, for: .screenScale2x)
		}

		completionHandler(TVTopShelfCarouselContent(style: .details, items: [item]))
	}
}
