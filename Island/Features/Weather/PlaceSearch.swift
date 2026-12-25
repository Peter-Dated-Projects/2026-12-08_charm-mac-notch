import CoreLocation

/// Finds a city by name with Apple's geocoder. It needs no Location permission: the name goes to Apple and
/// places come back. Where this Mac is never comes into it.
struct GeocoderPlaceSearch: PlaceSearching {
    func search(_ text: String) async throws -> [WeatherPlace] {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        let placemarks: [CLPlacemark]
        do {
            placemarks = try await CLGeocoder().geocodeAddressString(query)
        } catch let error as CLError where error.code == .geocodeFoundNoResult {
            return []
        }
        return placemarks.compactMap { placemark in
            guard let location = placemark.location else { return nil }
            let name = placemark.locality ?? placemark.name ?? query
            let region = [placemark.administrativeArea, placemark.country].compactMap { $0 }.filter { $0 != name }.joined(separator: ", ")
            return WeatherPlace(name: name, region: region, latitude: location.coordinate.latitude, longitude: location.coordinate.longitude,
                                timeZone: placemark.timeZone?.identifier)
        }
    }
}
