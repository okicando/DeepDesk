import CoreLocation
import Foundation
import MapKit
import Observation

/// A request may use a fresh city, but never waits for a location fix. Only the
/// opt-in flag is stored in defaults. Places and coordinates stay out of history.
@MainActor @Observable
final class CityLocation {
    static let shared = CityLocation()
    private static let key = "shareCityWithDeepSeek"
    private let defaults: UserDefaults
    private let lookup: () -> any CityLookup
    private let now: () -> Date
    @ObservationIgnored private var active: (any CityLookup)?
    private var result: CityResult?
    private(set) var enabled: Bool

    init(defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init,
         lookup: @escaping @MainActor () -> any CityLookup = { SystemCityLookup() }) {
        self.defaults = defaults
        self.now = now
        self.lookup = lookup
        enabled = defaults.bool(forKey: Self.key)
    }

    var city: String? {
        guard enabled, case let .found(name, date) = result,
              active?.authorized == true, Self.fresh(date, at: now()) else { return nil }
        return name
    }

    var status: String? {
        if let city { return city }
        if case .denied = result { return "未获定位授权" }
        guard enabled else { return nil }
        return result == nil ? "正在获取城市" : "暂未获取城市"
    }

    func setEnabled(_ value: Bool) {
        guard value != enabled else { return }
        suspend()
        enabled = value
        defaults.set(value, forKey: Self.key)
        if value { start(ask: true) }
    }

    func refreshIfNeeded() {
        guard enabled, city == nil else { return }
        if active != nil, result == nil { return }
        start(ask: false)
    }

    func suspend() {
        let old = active
        active = nil
        result = nil
        old?.cancel()
    }

    private func start(ask: Bool) {
        suspend()
        let source = lookup()
        active = source
        source.locate(ask: ask) { [weak self, weak source] value in
            guard let self, let source, active === source, enabled else { return }
            if case .denied = value { setEnabled(false) }
            result = value
        }
    }

    static func fresh(_ date: Date, at now: Date) -> Bool {
        (0..<900).contains(now.timeIntervalSince(date))
    }
}

enum CityResult {
    case found(String, Date), denied, unavailable
}

@MainActor
protocol CityLookup: AnyObject {
    var authorized: Bool { get }
    func locate(ask: Bool, completion: @escaping (CityResult) -> Void)
    func cancel()
}

/// Created on the main run loop only after the user opts in. The reverse lookup
/// reads Apple's city field exclusively, without street, district or coordinates.
@MainActor
private final class SystemCityLookup: NSObject, CityLookup, @preconcurrency CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var finish: ((CityResult) -> Void)?
    private var waitingForPermission = false
    private var reverseLookup: Task<Void, Never>?

    var authorized: Bool {
        #if os(macOS)
        manager.authorizationStatus == .authorizedAlways
        #else
        manager.authorizationStatus == .authorizedWhenInUse || manager.authorizationStatus == .authorizedAlways
        #endif
    }

    func locate(ask: Bool, completion: @escaping (CityResult) -> Void) {
        finish = completion
        manager.desiredAccuracy = kCLLocationAccuracyReduced
        manager.delegate = self
        if authorized {
            manager.requestLocation()
        } else if ask && manager.authorizationStatus == .notDetermined {
            waitingForPermission = true
            manager.requestWhenInUseAuthorization()
        } else {
            completion(.denied)
        }
    }

    func cancel() {
        finish = nil
        manager.delegate = nil
        manager.stopUpdatingLocation()
        reverseLookup?.cancel()
        reverseLookup = nil
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if authorized {
            if waitingForPermission {
                waitingForPermission = false
                manager.requestLocation()
            }
        } else if !waitingForPermission || manager.authorizationStatus != .notDetermined {
            finish?(.denied)
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        finish?(authorized ? .unavailable : .denied)
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last, location.horizontalAccuracy >= 0,
              CityLocation.fresh(location.timestamp, at: Date()), authorized else {
            finish?(.unavailable)
            return
        }
        reverseLookup = Task { [weak self] in
            let city = try? await Self.resolve(location)
            guard !Task.isCancelled, let self, authorized else { return }
            if let city, !city.isEmpty {
                finish?(.found(city, location.timestamp))
            } else {
                finish?(.unavailable)
            }
        }
    }

    private static func resolve(_ location: CLLocation) async throws -> String? {
        let locale = Locale(identifier: "zh-Hans")
        #if compiler(>=6.2)
        if #available(iOS 26, macOS 26, *) {
            guard let request = MKReverseGeocodingRequest(location: location) else { return nil }
            request.preferredLocale = locale
            return try await request.mapItems.first?.addressRepresentations?.cityName
        }
        #endif
        let placemarks = try await CLGeocoder().reverseGeocodeLocation(location, preferredLocale: locale)
        return placemarks.first?.locality
    }
}
