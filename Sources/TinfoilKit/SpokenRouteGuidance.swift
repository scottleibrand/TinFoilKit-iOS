import AVFoundation
import CoreLocation
import SwiftUI

@MainActor
final class SpokenRouteGuidance: NSObject, ObservableObject, @preconcurrency CLLocationManagerDelegate {
    @Published private(set) var isActive = false
    @Published private(set) var status: String?

    private let location = CLLocationManager()
    private let speech = AVSpeechSynthesizer()
    private var route: MapRoute?
    private var nextStep = 0
    private var approachDistance: CLLocationDistance = 25

    override init() {
        super.init()
        location.delegate = self
        speech.usesApplicationAudioSession = false
        location.desiredAccuracy = kCLLocationAccuracyBest
        location.distanceFilter = 5
    }

    func start(_ route: MapRoute, mode: MapTravelMode) {
        stop()
        guard !route.steps.isEmpty else { return }
        self.route = route
        approachDistance = mode == .driving ? 90 : 25
        location.activityType = mode == .driving ? .automotiveNavigation : .fitness
        isActive = true
        status = "Finding your position"
        updateAuthorization()
    }

    func stop() {
        endTracking()
        speech.stopSpeaking(at: .immediate)
        status = nil
    }

    private func endTracking() {
        location.stopUpdatingLocation()
        location.allowsBackgroundLocationUpdates = false
        route = nil
        nextStep = 0
        isActive = false
    }

    private func updateAuthorization() {
        guard isActive else { return }
        switch location.authorizationStatus {
        case .notDetermined:
            location.requestWhenInUseAuthorization()
        case .authorizedAlways, .authorizedWhenInUse:
            location.allowsBackgroundLocationUpdates = true
            location.showsBackgroundLocationIndicator = true
            location.pausesLocationUpdatesAutomatically = false
            location.startUpdatingLocation()
        default:
            stop()
            status = "Allow location access to hear directions."
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        updateAuthorization()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations fixes: [CLLocation]) {
        guard let route, let fix = fixes.last,
              abs(fix.timestamp.timeIntervalSinceNow) <= 15,
              fix.horizontalAccuracy >= 0, fix.horizontalAccuracy <= approachDistance else { return }
        if nextStep == route.steps.count {
            guard let destination = route.points.last, distance(from: fix, to: destination) <= 20 else { return }
            endTracking()
            speak("You have arrived.")
            return
        }
        let step = route.steps[nextStep]
        let distance = distance(from: fix, to: step.start)
        if distance > approachDistance {
            if nextStep == 0 { status = "Go to the start of the route" }
            return
        }
        if nextStep == route.steps.count - 1, distance > 20 { return }
        nextStep += 1
        speak(step.instruction)
        if nextStep == route.steps.count, let destination = route.points.last,
           self.distance(from: fix, to: destination) <= 20 {
            endTracking()
        }
    }

    private func distance(from fix: CLLocation, to point: MapRoute.Point) -> CLLocationDistance {
        fix.distance(from: CLLocation(latitude: point.latitude, longitude: point.longitude))
    }

    private func speak(_ instruction: String) {
        status = instruction
        speech.speak(AVSpeechUtterance(string: instruction))
    }
}
