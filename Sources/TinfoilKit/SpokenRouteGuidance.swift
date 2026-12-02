import AVFoundation
import CoreLocation
import SwiftUI

@MainActor
final class SpokenRouteGuidance: NSObject, ObservableObject, @preconcurrency CLLocationManagerDelegate {
    @Published private(set) var isActive = false
    @Published private(set) var status: String?
    @Published private(set) var isOffRoute = false

    private let location = CLLocationManager()
    private let speech = AVSpeechSynthesizer()
    private var route: MapRoute?
    private var nextStep = 0
    private var approachDistance: CLLocationDistance = 25
    private var deviation: RouteDeviation?
    private var lastFix: CLLocation?

    var recalculationOrigin: MapRoute.Point? {
        guard isOffRoute, let fix = deviation?.latestAcceptedFix,
              (-2...60).contains(Date.now.timeIntervalSince(fix.timestamp)) else { return nil }
        return .init(latitude: fix.coordinate.latitude, longitude: fix.coordinate.longitude)
    }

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
        deviation = RouteDeviation(points: route.points, mode: mode)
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
        deviation = nil
        lastFix = nil
        nextStep = 0
        isActive = false
        isOffRoute = false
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
              (-2...15).contains(Date.now.timeIntervalSince(fix.timestamp)),
              CLLocationCoordinate2DIsValid(fix.coordinate),
              fix.horizontalAccuracy >= 0, fix.horizontalAccuracy <= approachDistance,
              lastFix.map({ fix.timestamp > $0.timestamp }) ?? true else { return }
        lastFix = fix
        if nextStep > 0, deviation?.update(fix) == true {
            if !isOffRoute {
                isOffRoute = true
                speech.stopSpeaking(at: .immediate)
                speak("You are off the route.", languageCode: RouteNarrationLanguage.englishCode)
            }
            return
        }
        if isOffRoute {
            isOffRoute = false
            status = "Back on the route"
        }
        if nextStep == route.steps.count {
            guard let destination = route.points.last, Self.distance(from: fix, to: destination) <= 20 else { return }
            endTracking()
            speak("You have arrived.", languageCode: RouteNarrationLanguage.englishCode)
            return
        }
        guard let reached = Self.reachedStep(
            in: route.steps, startingAt: nextStep, fix: fix, approachDistance: approachDistance
        ) else {
            if nextStep == 0 { status = "Go to the start of the route" }
            return
        }
        nextStep = reached + 1
        speak(route.steps[reached].instruction, languageCode: route.languageCode)
        if nextStep == route.steps.count, let destination = route.points.last,
           Self.distance(from: fix, to: destination) <= 20 {
            endTracking()
        }
    }

    /// Recover from a missed update near a turn when a subsequent maneuver is clearly closer.
    static func reachedStep(
        in steps: [MapRoute.Step], startingAt next: Int, fix: CLLocation, approachDistance: CLLocationDistance
    ) -> Int? {
        guard steps.indices.contains(next) else { return nil }
        let expectedDistance = distance(from: fix, to: steps[next].start)
        let expectedRadius = next == steps.count - 1 ? 20 : approachDistance
        if expectedDistance <= expectedRadius { return next }
        guard next > 0, expectedDistance > approachDistance else { return nil }

        let lookahead = (next + 1)..<min(steps.count, next + 3)
        return lookahead.first { index in
            let radius = index == steps.count - 1 ? 20 : min(25, approachDistance)
            let distance = distance(from: fix, to: steps[index].start)
            return distance <= radius && expectedDistance - distance > fix.horizontalAccuracy
        }
    }

    private static func distance(from fix: CLLocation, to point: MapRoute.Point) -> CLLocationDistance {
        fix.distance(from: CLLocation(latitude: point.latitude, longitude: point.longitude))
    }

    private func speak(_ instruction: String, languageCode: String?) {
        status = instruction
        let utterance = AVSpeechUtterance(string: instruction)
        if let languageCode {
            guard let voice = AVSpeechSynthesisVoice(language: languageCode) else { return }
            utterance.voice = voice
        }
        speech.speak(utterance)
    }
}
