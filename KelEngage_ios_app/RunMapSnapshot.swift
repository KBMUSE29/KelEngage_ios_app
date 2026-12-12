import Foundation
import MapKit
#if canImport(UIKit)
import UIKit
#endif

/// Draws a run's route on an Apple Maps snapshot, colored by heart-rate zone, as a JPEG data URI for the upload.
/// Kel Engage (a claude.ai artifact) can't load map tiles but can show a data: image, so the map is made here.
/// Any failure gives nil and the run is uploaded without a map: a map never blocks an upload.
enum RunMapSnapshot {
    /// Points; at scale 2 that's 780 × 520 px, about 80–200 KB as JPEG (the Companion takes up to ~730 KB).
    static let size = CGSize(width: 390, height: 260)
    static let scale: CGFloat = 2
    static let jpegQuality: CGFloat = 0.7

    static func dataURI(route: [Run.RoutePoint], samples: [Run.HeartRateSample], zones: HeartRateZones) async -> String? {
        #if canImport(UIKit)
        guard route.count >= 2 else { return nil }
        let options = MKMapSnapshotter.Options()
        options.mapRect = fittedRect(route)
        options.size = size
        options.traitCollection = UITraitCollection(traitsFrom: [
            UITraitCollection(displayScale: scale),
            UITraitCollection(userInterfaceStyle: .light),
        ])
        options.pointOfInterestFilter = .excludingAll

        let snapshot: MKMapSnapshotter.Snapshot
        do {
            snapshot = try await MKMapSnapshotter(options: options).start()
        } catch {
            return nil
        }

        let segments = zones.segments(route: route, samples: samples)
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            snapshot.image.draw(at: .zero)
            let cg = context.cgContext
            cg.setLineCap(.round)
            cg.setLineJoin(.round)
            func point(_ p: Run.RoutePoint) -> CGPoint {
                snapshot.point(for: CLLocationCoordinate2D(latitude: p.lat, longitude: p.lon))
            }
            // A thin white casing first, so the colors read on any map background.
            for (width, casing) in [(CGFloat(6), true), (CGFloat(4), false)] {
                for segment in segments {
                    guard let first = segment.points.first else { continue }
                    cg.beginPath()
                    cg.move(to: point(first))
                    for p in segment.points.dropFirst() { cg.addLine(to: point(p)) }
                    cg.setLineWidth(width)
                    cg.setStrokeColor(casing ? UIColor.white.cgColor : color(segment.zone).cgColor)
                    cg.strokePath()
                }
            }
            // Start: green dot. End: black and white ring (stays visible when a loop ends where it started).
            dot(cg, at: point(route[route.count - 1]), radius: 6, fill: .white, stroke: .black)
            dot(cg, at: point(route[0]), radius: 4.5, fill: .systemGreen, stroke: .white)
        }
        guard let jpeg = image.jpegData(compressionQuality: jpegQuality) else { return nil }
        return "data:image/jpeg;base64," + jpeg.base64EncodedString()
        #else
        return nil
        #endif
    }

    /// The route's bounding box with a margin, widened to the snapshot's aspect ratio so nothing is cut or stretched.
    static func fittedRect(_ route: [Run.RoutePoint]) -> MKMapRect {
        let points = route.map { MKMapPoint(CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon)) }
        var minX = points[0].x, maxX = minX, minY = points[0].y, maxY = minY
        for p in points {
            minX = min(minX, p.x); maxX = max(maxX, p.x)
            minY = min(minY, p.y); maxY = max(maxY, p.y)
        }
        var width = max(maxX - minX, 200), height = max(maxY - minY, 200)
        width *= 1.25; height *= 1.25
        let aspect = size.width / size.height
        if width / height < aspect { width = height * aspect } else { height = width / aspect }
        return MKMapRect(x: (minX + maxX - width) / 2, y: (minY + maxY - height) / 2, width: width, height: height)
    }

    #if canImport(UIKit)
    private static func color(_ zone: Int?) -> UIColor {
        guard let zone else { return .systemBlue }
        switch zone {
        case 1: return .systemBlue
        case 2: return .systemGreen
        case 3: return .systemYellow
        case 4: return .systemOrange
        default: return .systemRed
        }
    }

    private static func dot(_ cg: CGContext, at p: CGPoint, radius: CGFloat, fill: UIColor, stroke: UIColor) {
        let rect = CGRect(x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2)
        cg.setFillColor(fill.cgColor)
        cg.fillEllipse(in: rect)
        cg.setLineWidth(2)
        cg.setStrokeColor(stroke.cgColor)
        cg.strokeEllipse(in: rect)
    }
    #endif
}
