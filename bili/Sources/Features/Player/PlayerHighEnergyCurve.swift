import Foundation
import SwiftUI

nonisolated struct PlayerHighEnergyData: Equatable, Sendable {
    let stepSeconds: Double
    let values: [Double]

    private struct RawResponse: Decodable {
        let step_sec: Double?
        let events: RawEvents?
    }

    private struct RawEvents: Decodable {
        let `default`: [Double]?
    }

    static func decode(from data: Data) -> PlayerHighEnergyData? {
        guard let decoded = try? JSONDecoder().decode(RawResponse.self, from: data),
              let values = decoded.events?.default,
              values.count >= 2
        else { return nil }
        let step = (decoded.step_sec ?? 1.0)
        return PlayerHighEnergyData(
            stepSeconds: step > 0 && step.isFinite ? step : 1.0,
            values: values
        )
    }
}

nonisolated enum PlayerHighEnergyCurveSampler {
    static func normalizedPeaks(values: [Double], columns: Int) -> [Double] {
        guard values.count >= 2 else { return [] }
        let targetColumns = min(max(columns, 2), 256)
        let sanitized = values.map { value -> Double in
            value.isFinite && value > 0 ? value : 0
        }
        guard let maxValue = sanitized.max(), maxValue > 0 else { return [] }

        var sampled = [Double]()
        sampled.reserveCapacity(targetColumns)
        let count = sanitized.count
        for col in 0..<targetColumns {
            let start = col * count / targetColumns
            let end = max(start + 1, (col + 1) * count / targetColumns)
            let bucketMax = sanitized[start..<min(end, count)].max() ?? 0
            sampled.append(min(max(bucketMax / maxValue, 0), 1))
        }

        // Light 3-point smoothing so the curve reads cleanly above the scrubber.
        var smoothed = sampled
        if sampled.count >= 3 {
            for i in 1..<(sampled.count - 1) {
                smoothed[i] = (sampled[i - 1] * 0.25) + (sampled[i] * 0.5) + (sampled[i + 1] * 0.25)
            }
        }
        return smoothed
    }
}

actor PlayerHighEnergyService {
    static let shared = PlayerHighEnergyService()

    private var cache: [Int: [Double]] = [:]
    private var insertionOrder: [Int] = []
    private let maxCacheCount = 64

    func fetchValues(forCID cid: Int) async -> [Double] {
        guard cid > 0 else { return [] }
        if let cached = cache[cid] {
            return cached
        }
        guard let url = URL(string: "https://bvc.bilivideo.com/pbp/data?cid=\(cid)") else {
            return []
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 6.0
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  let parsed = PlayerHighEnergyData.decode(from: data)
            else {
                store([], for: cid)
                return []
            }
            store(parsed.values, for: cid)
            return parsed.values
        } catch {
            return []
        }
    }

    private func store(_ values: [Double], for cid: Int) {
        if cache[cid] == nil {
            insertionOrder.append(cid)
            if insertionOrder.count > maxCacheCount, let oldest = insertionOrder.first {
                insertionOrder.removeFirst()
                cache.removeValue(forKey: oldest)
            }
        }
        cache[cid] = values
    }
}

struct PlayerHighEnergyCurveView: View {
    let values: [Double]
    let progress: Double

    @State private var peaks: [Double] = []

    private struct SampleKey: Equatable {
        let count: Int
        let first: Double
        let last: Double
        let columns: Int
    }

    var body: some View {
        GeometryReader { geometry in
            let columns = min(256, max(2, Int((geometry.size.width / 3).rounded())))
            let clampedProgress = min(max(progress, 0), 1)
            Canvas { context, size in
                guard peaks.count >= 2 else { return }
                var areaPath = Path()
                areaPath.move(to: CGPoint(x: 0, y: size.height))
                var strokePath = Path()
                for (index, peak) in peaks.enumerated() {
                    let x = size.width * Double(index) / Double(max(1, peaks.count - 1))
                    let y = size.height * (1 - peak)
                    let point = CGPoint(x: x, y: y)
                    areaPath.addLine(to: point)
                    if index == 0 {
                        strokePath.move(to: point)
                    } else {
                        strokePath.addLine(to: point)
                    }
                }
                areaPath.addLine(to: CGPoint(x: size.width, y: size.height))
                areaPath.closeSubpath()

                context.fill(areaPath, with: .color(.white.opacity(0.22)))
                if clampedProgress > 0 {
                    var playedContext = context
                    playedContext.clip(to: Path(CGRect(
                        x: 0,
                        y: 0,
                        width: size.width * clampedProgress,
                        height: size.height
                    )))
                    playedContext.fill(areaPath, with: .color(.white.opacity(0.45)))
                }
                context.stroke(strokePath, with: .color(.white.opacity(0.42)), lineWidth: 1)
            }
            .task(id: SampleKey(
                count: values.count,
                first: values.first ?? 0,
                last: values.last ?? 0,
                columns: columns
            )) {
                let sourceValues = values
                let work = Task.detached(priority: .utility) {
                    PlayerHighEnergyCurveSampler.normalizedPeaks(values: sourceValues, columns: columns)
                }
                let sampled = await withTaskCancellationHandler {
                    await work.value
                } onCancel: {
                    work.cancel()
                }
                if !Task.isCancelled {
                    peaks = sampled
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
