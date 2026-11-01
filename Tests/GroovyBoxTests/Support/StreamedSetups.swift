import Foundation
@testable import GroovyBox
import GroovyDSP

/// The streamed setups a publisher publishes for `pattern`: what the
/// exporter renders every track from.
func makeStreamedSetups(pattern: SequencerPattern) -> [GDSPTrackSetup] {
    let streaming = StreamingVoices(sampleRate: Const.sampleRate)
    let publisher = StreamedSetupPublisher()
    publisher.streaming = streaming
    publisher.publishAll(tracks: pattern.tracks, userParams: [:])
    publisher.waitUntilIdle()
    return streaming.lastSetups
}
