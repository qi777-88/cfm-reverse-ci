import Foundation
import CoreLocation

final class LocationProbe: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var completion: ((CLLocationCoordinate2D?, String?) -> Void)?

    func request(_ completion: @escaping (CLLocationCoordinate2D?, String?) -> Void) {
        self.completion = completion
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways: manager.requestLocation()
        default: finish(nil, nil)
        }
    }

    private func finish(_ c: CLLocationCoordinate2D?, _ addr: String?) {
        completion?(c, addr)
        completion = nil
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways: manager.requestLocation()
        case .denied, .restricted: finish(nil, nil)
        default: break
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.first else { return finish(nil, nil) }
        CLGeocoder().reverseGeocodeLocation(loc) { [weak self] places, _ in
            let p = places?.first
            let addr = [p?.administrativeArea, p?.locality, p?.subLocality, p?.thoroughfare]
                .compactMap { $0 }.joined(separator: "")
            self?.finish(loc.coordinate, addr.isEmpty ? nil : addr)
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        finish(nil, nil)
    }
}
