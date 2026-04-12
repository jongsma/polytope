import Foundation

struct ReverbPrimes {
    // FDN base delay line lengths at 44100 Hz (8 mutually coprime primes)
    // Scale by (sampleRate / 44100) * roomSize for other rates/sizes
    static let fdnBaseLengths: [Int] = [1559, 1481, 1367, 1249, 1171, 1049, 983, 877]

    // Schroeder diffusion comb filters (4 coprime)
    static let diffusionCombLengths: [Int] = [1687, 1601, 2053, 2251]

    // Schroeder diffusion allpass filters (2 coprime, shorter)
    static let diffusionAllpassLengths: [Int] = [389, 307]

    // Spring reverb allpass chain lengths per spring (3 springs, 4 stages each)
    static let springAllpassLengths: [[Int]] = [
        [97, 139, 173, 211],
        [113, 163, 197, 241],
        [127, 181, 223, 269]
    ]

    // Plate reverb allpass lengths (Dattorro-style diffuser + tank)
    static let plateAllpassLengths: [Int] = [142, 107, 379, 277, 672, 908, 1800, 2656]
}
