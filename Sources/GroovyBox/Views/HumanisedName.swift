import Foundation

extension String {
    /// Split CamelCase identifiers into space-separated words for display.
    /// "PitchSweepDrum" -> "Pitch Sweep Drum"; "FM2Op" -> "FM2 Op";
    /// "VOSIM" stays "VOSIM"; already-spaced names ("Drunk Drummer") pass
    /// through unchanged.
    var humanisedIdentifier: String {
        self
            .replacingOccurrences(of: "([a-z])([A-Z])",
                                  with: "$1 $2",
                                  options: .regularExpression)
            .replacingOccurrences(of: "([A-Z]+\\d*)([A-Z][a-z])",
                                  with: "$1 $2",
                                  options: .regularExpression)
    }
}
