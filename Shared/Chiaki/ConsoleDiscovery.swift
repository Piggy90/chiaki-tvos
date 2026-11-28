import ChiakiCore
import Foundation

/// Een PlayStation die op het thuisnetwerk antwoordde.
struct DiscoveredConsole: Identifiable, Hashable {
	var id: String { hostID ?? address }
	let address: String
	let name: String
	let hostID: String?
	let isPS5: Bool
	let power: ConsoleStatus.Power
}

/// Zoekt PlayStations op het thuisnetwerk.
///
/// Geen broadcast: daarvoor wil iOS/tvOS de multicast-entitlement, en die krijgt een gratis
/// Apple ID (sideloaden) niet. In plaats daarvan krijgt elk adres in het eigen /24-netwerk een
/// eigen SRCH-pakket (unicast), zoals Akira op de Switch doet. 254 kleine UDP-pakketjes.
enum ConsoleDiscovery {
	static func scan(timeout: TimeInterval = 2.5) async -> [DiscoveredConsole] {
		await withCheckedContinuation { continuation in
			DispatchQueue.global(qos: .userInitiated).async {
				continuation.resume(returning: scanBlocking(timeout: timeout))
			}
		}
	}

	/// Verzamelt antwoorden uit de discovery-thread
	private final class Collector {
		let lock = NSLock()
		var found: [String: DiscoveredConsole] = [:]
	}

	private static func scanBlocking(timeout: TimeInterval) -> [DiscoveredConsole] {
		let targets = sweepTargets()
		guard !targets.isEmpty else { return [] }

		let discovery = UnsafeMutablePointer<ChiakiDiscovery>.allocate(capacity: 1)
		let thread = UnsafeMutablePointer<ChiakiDiscoveryThread>.allocate(capacity: 1)
		defer {
			discovery.deallocate()
			thread.deallocate()
		}
		guard chiaki_discovery_init(discovery, ChiakiLogger.shared.log, sa_family_t(AF_INET)) == CHIAKI_ERR_SUCCESS else { return [] }
		defer { chiaki_discovery_fini(discovery) }

		let collector = Collector()
		let collectorPtr = Unmanaged.passRetained(collector)
		defer { collectorPtr.release() }

		let started = chiaki_discovery_thread_start(thread, discovery, { host, user in
			guard let host, let user else { return }
			let collector = Unmanaged<Collector>.fromOpaque(user).takeUnretainedValue()
			// host is alleen geldig tijdens de callback: meteen kopiëren
			let h = host.pointee
			guard let addr = h.host_addr.map({ String(cString: $0) }) else { return }
			let power: ConsoleStatus.Power = switch h.state {
			case CHIAKI_DISCOVERY_HOST_STATE_READY: .ready
			case CHIAKI_DISCOVERY_HOST_STATE_STANDBY: .standby
			default: .unknown
			}
			let console = DiscoveredConsole(
				address: addr,
				name: h.host_name.map { String(cString: $0) } ?? addr,
				hostID: h.host_id.map { String(cString: $0) },
				isPS5: chiaki_discovery_host_is_ps5(host),
				power: power)
			collector.lock.lock()
			collector.found[console.id] = console
			collector.lock.unlock()
		}, collectorPtr.toOpaque())
		guard started == CHIAKI_ERR_SUCCESS else { return [] }
		defer { chiaki_discovery_thread_stop(thread) }

		let version = strdup(CHIAKI_DISCOVERY_PROTOCOL_VERSION_PS5)
		defer { free(version) }
		var packet = ChiakiDiscoveryPacket()
		packet.cmd = CHIAKI_DISCOVERY_CMD_SRCH
		packet.protocol_version = version

		// Twee rondes: UDP kan een pakketje verliezen
		for round in 0..<2 {
			for target in targets {
				var addr = sockaddr_in()
				addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
				addr.sin_family = sa_family_t(AF_INET)
				addr.sin_port = in_port_t(UInt16(CHIAKI_DISCOVERY_PORT_PS5).bigEndian)
				addr.sin_addr.s_addr = target.bigEndian
				_ = withUnsafeMutablePointer(to: &addr) {
					$0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
						chiaki_discovery_send(discovery, &packet, $0, MemoryLayout<sockaddr_in>.size)
					}
				}
			}
			Thread.sleep(forTimeInterval: round == 0 ? timeout * 0.4 : timeout * 0.6)
		}

		collector.lock.lock()
		defer { collector.lock.unlock() }
		return collector.found.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
	}

	/// Alle adressen in het /24-netwerk van elke actieve IPv4-interface (behalve het eigen adres).
	/// Grotere netwerken worden tot de eigen /24 beperkt.
	static func sweepTargets() -> [UInt32] {
		var targets = Set<UInt32>()
		var list: UnsafeMutablePointer<ifaddrs>?
		guard getifaddrs(&list) == 0, let first = list else { return [] }
		defer { freeifaddrs(list) }
		for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
			let entry = pointer.pointee
			let flags = Int32(entry.ifa_flags)
			guard flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0,
			      let address = entry.ifa_addr, address.pointee.sa_family == sa_family_t(AF_INET),
			      let netmask = entry.ifa_netmask
			else { continue }
			let own = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
			var mask = netmask.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
			// alleen privé-netwerken (10/8, 172.16/12, 192.168/16)
			let isPrivate = own >> 24 == 10 || own >> 20 == 0xAC1 || own >> 16 == 0xC0A8
			guard isPrivate else { continue }
			if mask < 0xFFFF_FF00 { mask = 0xFFFF_FF00 }
			let network = own & mask
			let broadcast = network | ~mask
			guard broadcast > network + 1 else { continue }
			for host in (network + 1)..<broadcast where host != own { targets.insert(host) }
		}
		return Array(targets)
	}
}
