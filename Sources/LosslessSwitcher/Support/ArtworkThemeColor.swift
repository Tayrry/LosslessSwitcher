import AppKit
import CoreImage
import Foundation

enum ArtworkThemeColor {
    struct Components: Sendable {
        let red: Double
        let green: Double
        let blue: Double
        let usesLightGlass: Bool
    }

    fileprivate final class CacheEntry: NSObject {
        let components: Components

        init(_ components: Components) {
            self.components = components
        }
    }

    private struct Sample {
        let hue: CGFloat
        let saturation: CGFloat
        let brightness: CGFloat
        let red: CGFloat
        let green: CGFloat
        let blue: CGFloat
        let weight: CGFloat
    }

    private static let renderer = ArtworkThemeColorRenderer()
    private static let cache = ArtworkThemeColorCache()

    static func extract(from url: URL) -> Components? {
        let cacheKey = url as NSURL
        if let cached = cache.components(for: cacheKey) {
            return cached
        }

        guard let image = CIImage(contentsOf: url), !image.extent.isEmpty else {
            return nil
        }

        let sampleSize = 48
        let scale = min(
            CGFloat(sampleSize) / image.extent.width,
            CGFloat(sampleSize) / image.extent.height
        )
        let sampledImage = image
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            .cropped(to: CGRect(x: 0, y: 0, width: sampleSize, height: sampleSize))

        let pixels = renderer.rgba8Pixels(
            for: sampledImage,
            width: sampleSize,
            height: sampleSize
        )

        let bucketCount = 30
        var huePopulation = [CGFloat](repeating: 0, count: bucketCount)
        var hueChroma = [CGFloat](repeating: 0, count: bucketCount)
        var samples: [Sample] = []
        var chromaticWeight: CGFloat = 0
        var luminanceTotal: CGFloat = 0
        var opacityWeight: CGFloat = 0
        var lightPixelWeight: CGFloat = 0
        var redTotal: CGFloat = 0
        var greenTotal: CGFloat = 0
        var blueTotal: CGFloat = 0
        var rgbWeight: CGFloat = 0

        for index in stride(from: 0, to: pixels.count, by: 4) {
            let alpha = CGFloat(pixels[index + 3]) / 255
            guard alpha > 0.5 else {
                continue
            }

            let pixelIndex = index / 4
            let x = CGFloat(pixelIndex % sampleSize) / CGFloat(sampleSize - 1)
            let y = CGFloat(pixelIndex / sampleSize) / CGFloat(sampleSize - 1)
            let centerDistance = hypot(x - 0.5, y - 0.5) / 0.707
            let spatialWeight = 0.72 + 0.38 * (1 - min(centerDistance, 1))

            let color = NSColor(
                red: CGFloat(pixels[index]) / 255,
                green: CGFloat(pixels[index + 1]) / 255,
                blue: CGFloat(pixels[index + 2]) / 255,
                alpha: alpha
            )
            var hue: CGFloat = 0
            var saturation: CGFloat = 0
            var brightness: CGFloat = 0
            var resolvedAlpha: CGFloat = 0
            color.getHue(
                &hue,
                saturation: &saturation,
                brightness: &brightness,
                alpha: &resolvedAlpha
            )

            let red = CGFloat(pixels[index]) / 255
            let green = CGFloat(pixels[index + 1]) / 255
            let blue = CGFloat(pixels[index + 2]) / 255
            let luminance = red * 0.2126 + green * 0.7152 + blue * 0.0722
            let isCoolHighlight = hue >= 0.48
                && hue <= 0.66
                && brightness >= 0.64
                && saturation <= 0.58
            let neutralWeight = max(0.18, 1 - abs(brightness - 0.56) * 1.15)
                * alpha
                * spatialWeight

            luminanceTotal += luminance * alpha
            opacityWeight += alpha
            if luminance >= 0.68 {
                lightPixelWeight += alpha
            }
            redTotal += red * neutralWeight
            greenTotal += green * neutralWeight
            blueTotal += blue * neutralWeight
            rgbWeight += neutralWeight

            guard saturation >= 0.08, brightness >= 0.08, brightness <= 0.98 else {
                continue
            }

            let midtoneWeight = max(0.24, 1 - abs(brightness - 0.58) * 1.2)
            let chromaPreference = pow(saturation, 1.08)
            let colorfulnessBoost = 0.28 + chromaPreference * 2.2
            let pastelCoolPenalty: CGFloat = isCoolHighlight ? 0.64 : 1
            let populationWeight = alpha
                * midtoneWeight
                * spatialWeight
                * colorfulnessBoost
                * pastelCoolPenalty
            let chromaWeight = populationWeight * saturation
            let bucket = min(Int(hue * CGFloat(bucketCount)), bucketCount - 1)

            huePopulation[bucket] += populationWeight
            hueChroma[bucket] += chromaWeight
            chromaticWeight += populationWeight
            samples.append(
                Sample(
                    hue: hue,
                    saturation: saturation,
                    brightness: brightness,
                    red: red,
                    green: green,
                    blue: blue,
                    weight: populationWeight
                )
            )
        }

        guard opacityWeight > 0, rgbWeight > 0 else {
            return nil
        }

        let averageLuminance = luminanceTotal / opacityWeight
        let lightPixelRatio = lightPixelWeight / opacityWeight
        let usesLightGlass = averageLuminance >= 0.6 && lightPixelRatio >= 0.55

        guard !samples.isEmpty else {
            return cachedComponents(
                neutralComponents(
                    red: redTotal / rgbWeight,
                    green: greenTotal / rgbWeight,
                    blue: blueTotal / rgbWeight,
                    luminance: averageLuminance,
                    usesLightGlass: usesLightGlass
                ),
                forKey: cacheKey
            )
        }

        let prefersWarmPastelAccent = averageLuminance >= 0.58 || lightPixelRatio >= 0.45
        let scores = huePopulation.indices.map { index in
            let population = smoothedValue(huePopulation, at: index)
            let chroma = smoothedValue(hueChroma, at: index)
            let averageSaturation = chroma / max(population, 0.001)
            let saturationPreference = pow(max(averageSaturation, 0.01), 0.74)
            let hue = (CGFloat(index) + 0.5) / CGFloat(bucketCount)
            let huePreference = prefersWarmPastelAccent
                ? pastelHuePreference(hue)
                : 1
            return population * (0.2 + saturationPreference * 2.05) * huePreference
        }
        guard let dominantBucket = dominantBucket(
            from: scores,
            prefersWarmPastelAccent: prefersWarmPastelAccent
        ) else {
            return nil
        }

        let dominantPopulation = smoothedValue(huePopulation, at: dominantBucket)
        let chromaticRatio = chromaticWeight / opacityWeight
        let dominantCoverage = dominantPopulation / opacityWeight
        let minimumChromaticRatio: CGFloat = prefersWarmPastelAccent ? 0.024 : 0.038
        let minimumDominantCoverage: CGFloat = prefersWarmPastelAccent ? 0.007 : 0.011
        guard chromaticRatio >= minimumChromaticRatio,
              dominantCoverage >= minimumDominantCoverage else {
            return cachedComponents(
                neutralComponents(
                    red: redTotal / rgbWeight,
                    green: greenTotal / rgbWeight,
                    blue: blueTotal / rgbWeight,
                    luminance: averageLuminance,
                    usesLightGlass: usesLightGlass
                ),
                forKey: cacheKey
            )
        }

        let bucketCenter = (CGFloat(dominantBucket) + 0.5) / CGFloat(bucketCount)
        var hueX: CGFloat = 0
        var hueY: CGFloat = 0
        var saturationTotal: CGFloat = 0
        var brightnessTotal: CGFloat = 0
        var selectedRedTotal: CGFloat = 0
        var selectedGreenTotal: CGFloat = 0
        var selectedBlueTotal: CGFloat = 0
        var selectedWeight: CGFloat = 0

        for sample in samples {
            let distance = circularHueDistance(sample.hue, bucketCenter)
            guard distance <= 3.5 / CGFloat(bucketCount) else {
                continue
            }

            let weight = sample.weight * (0.38 + pow(sample.saturation, 0.78) * 0.82)
            let angle = sample.hue * 2 * .pi
            hueX += cos(angle) * weight
            hueY += sin(angle) * weight
            saturationTotal += sample.saturation * weight
            brightnessTotal += sample.brightness * weight
            selectedRedTotal += sample.red * weight
            selectedGreenTotal += sample.green * weight
            selectedBlueTotal += sample.blue * weight
            selectedWeight += weight
        }

        guard selectedWeight > 0 else {
            return nil
        }

        let rawHue = atan2(hueY, hueX) / (2 * .pi)
        let hue = rawHue < 0 ? rawHue + 1 : rawHue
        let averageSaturation = saturationTotal / selectedWeight
        let averageBrightness = brightnessTotal / selectedWeight
        let targetBrightness = accentBrightness(
            hue: hue,
            sourceBrightness: averageBrightness
        )
        let adjustedColor = NSColor(
            hue: hue,
            saturation: min(max(averageSaturation * 1.28, 0.36), 0.68),
            brightness: targetBrightness,
            alpha: 1
        )
        guard let adjustedRGB = adjustedColor.usingColorSpace(.deviceRGB) else {
            return nil
        }
        let sourceAccent = NSColor(
            red: selectedRedTotal / selectedWeight,
            green: selectedGreenTotal / selectedWeight,
            blue: selectedBlueTotal / selectedWeight,
            alpha: 1
        )
        let finalColor = blend(
            adjustedRGB,
            with: sourceAccent,
            amount: prefersWarmPastelAccent ? 0.32 : 0.2
        )
        guard let finalRGB = finalColor.usingColorSpace(.deviceRGB) else {
            return nil
        }

        return cachedComponents(
            Components(
                red: Double(finalRGB.redComponent),
                green: Double(finalRGB.greenComponent),
                blue: Double(finalRGB.blueComponent),
                usesLightGlass: usesLightGlass
            ),
            forKey: cacheKey
        )
    }

    private static func cachedComponents(_ components: Components?, forKey key: NSURL) -> Components? {
        if let components {
            cache.insert(components, for: key)
        }
        return components
    }

    private static func neutralComponents(
        red: CGFloat,
        green: CGFloat,
        blue: CGFloat,
        luminance: CGFloat,
        usesLightGlass: Bool
    ) -> Components? {
        let averageColor = NSColor(red: red, green: green, blue: blue, alpha: 1)
        var hue: CGFloat = 0
        var saturation: CGFloat = 0
        var brightness: CGFloat = 0
        var alpha: CGFloat = 0
        averageColor.getHue(
            &hue,
            saturation: &saturation,
            brightness: &brightness,
            alpha: &alpha
        )

        let neutralColor: NSColor
        if saturation < 0.045 {
            let neutralBrightness = min(max(0.54 + luminance * 0.12, 0.56), 0.68)
            neutralColor = NSColor(
                hue: 0.58,
                saturation: 0.055,
                brightness: neutralBrightness,
                alpha: 1
            )
        } else {
            neutralColor = NSColor(
                hue: hue,
                saturation: min(max(saturation * 1.5, 0.16), 0.34),
                brightness: min(max(brightness, 0.64), 0.76),
                alpha: 1
            )
        }

        guard let rgb = neutralColor.usingColorSpace(.deviceRGB) else {
            return nil
        }
        return Components(
            red: Double(rgb.redComponent),
            green: Double(rgb.greenComponent),
            blue: Double(rgb.blueComponent),
            usesLightGlass: usesLightGlass
        )
    }

    private static func smoothedValue(_ values: [CGFloat], at index: Int) -> CGFloat {
        let weights: [CGFloat] = [1, 0.72, 0.38]
        var result = values[index]

        for distance in 1..<weights.count {
            let previous = values[(index - distance + values.count) % values.count]
            let next = values[(index + distance) % values.count]
            result += (previous + next) * weights[distance]
        }

        return result
    }

    private static func circularHueDistance(_ lhs: CGFloat, _ rhs: CGFloat) -> CGFloat {
        let distance = abs(lhs - rhs)
        return min(distance, 1 - distance)
    }

    private static func pastelHuePreference(_ hue: CGFloat) -> CGFloat {
        if hue >= 0.86 || hue <= 0.08 {
            return 1.42
        }
        if hue >= 0.74 && hue < 0.86 {
            return 1.22
        }
        if hue > 0.08 && hue <= 0.16 {
            return 1.18
        }
        if hue >= 0.50 && hue <= 0.66 {
            return 0.64
        }
        return 1
    }

    private static func dominantBucket(
        from scores: [CGFloat],
        prefersWarmPastelAccent: Bool
    ) -> Int? {
        guard let topBucket = scores.indices.max(by: { scores[$0] < scores[$1] }) else {
            return nil
        }
        guard prefersWarmPastelAccent else {
            return topBucket
        }

        let warmBuckets = scores.indices.filter { index in
            let hue = (CGFloat(index) + 0.5) / CGFloat(scores.count)
            return hue >= 0.74 || hue <= 0.16
        }
        guard let warmBucket = warmBuckets.max(by: { scores[$0] < scores[$1] }),
              scores[warmBucket] >= scores[topBucket] * 0.68 else {
            return topBucket
        }

        return warmBucket
    }

    private static func blend(
        _ color: NSColor,
        with source: NSColor,
        amount: CGFloat
    ) -> NSColor {
        guard let color = color.usingColorSpace(.deviceRGB),
              let source = source.usingColorSpace(.deviceRGB) else {
            return color
        }

        let clampedAmount = min(max(amount, 0), 1)
        let inverseAmount = 1 - clampedAmount
        return NSColor(
            red: color.redComponent * inverseAmount + source.redComponent * clampedAmount,
            green: color.greenComponent * inverseAmount + source.greenComponent * clampedAmount,
            blue: color.blueComponent * inverseAmount + source.blueComponent * clampedAmount,
            alpha: 1
        )
    }

    private static func accentBrightness(
        hue: CGFloat,
        sourceBrightness: CGFloat
    ) -> CGFloat {
        // Yellow and yellow-green produce much more perceived luminance than
        // blue or red at the same HSV brightness.
        let isHighLuminanceHue = hue >= 0.11 && hue <= 0.43
        let upperBound: CGFloat = isHighLuminanceHue ? 0.66 : 0.73
        return min(max(sourceBrightness, 0.58), upperBound)
    }
}

private final class ArtworkThemeColorRenderer: @unchecked Sendable {
    private let lock = NSLock()
    private let context = CIContext(options: [
        .workingColorSpace: NSNull()
    ])

    func rgba8Pixels(for image: CIImage, width: Int, height: Int) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)

        lock.lock()
        defer { lock.unlock() }
        context.render(
            image,
            toBitmap: &pixels,
            rowBytes: width * 4,
            bounds: CGRect(x: 0, y: 0, width: width, height: height),
            format: .RGBA8,
            colorSpace: CGColorSpaceCreateDeviceRGB()
        )

        return pixels
    }
}

private final class ArtworkThemeColorCache: @unchecked Sendable {
    private let storage: NSCache<NSURL, ArtworkThemeColor.CacheEntry> = {
        let cache = NSCache<NSURL, ArtworkThemeColor.CacheEntry>()
        cache.countLimit = 128
        return cache
    }()

    func components(for key: NSURL) -> ArtworkThemeColor.Components? {
        storage.object(forKey: key)?.components
    }

    func insert(_ components: ArtworkThemeColor.Components, for key: NSURL) {
        storage.setObject(ArtworkThemeColor.CacheEntry(components), forKey: key)
    }
}
