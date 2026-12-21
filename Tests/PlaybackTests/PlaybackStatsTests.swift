import Playback
import Testing

struct PlaybackStatsTests {
    @Test func playingDolbyVision() throws {
        let stats = try #require(PlaybackStats("""
            Rendering state: Playing
            Playing bitrate (a/v): 128 / 11388 (3840x2160)
            Buffering bitrate (a/v): 192 / 17680
            Audio Track: Codec: audio/mp4;codecs=ec-3 Channels: 5.1
            Video Track: Codec: video/mp4;codecs=dvhe.05.01 (hevc, dv, prk)
            HDR support: true (media-capabilities)
            """))
        #expect(stats.isPlaying == true)
        #expect(stats.width == 3840)
        #expect(stats.height == 2160)
        #expect(stats.videoKbps == 11388)
        #expect(stats.audioKbps == 128)
        #expect(stats.audioCodec == "ec-3")
        #expect(stats.audioChannels == "5.1")
        #expect(stats.codec == "dvhe.05.01")
        #expect(stats.hdrSupported == true)
        #expect(stats.is4K)
        #expect(stats.isDolbyVision)
    }

    @Test func fullHDWithWindowsLineEndings() throws {
        let text = [
            "Playing bitrate (a/v): 192 / 2114 (1920x1080)",
            "Video Track: Codec: video/mp4;codecs=av01.0.04M.08 (av1, prk)",
            "HDR support: false (disabled)"
        ].joined(separator: "\r\n")
        let stats = try #require(PlaybackStats(text))
        #expect(stats.width == 1920)
        #expect(stats.height == 1080)
        #expect(stats.videoKbps == 2114)
        #expect(stats.codec == "av01.0.04M.08")
        #expect(stats.hdrSupported == false)
        #expect(stats.isPlaying == nil)
        #expect(stats.renderingState == nil)
        #expect(stats.frameRate == nil)
        #expect(stats.totalFrames == nil)
        #expect(stats.droppedFrames == nil)
        #expect(!stats.is4K)
        #expect(!stats.isDolbyVision)
    }

    @Test func capabilityAndBufferDoNotIdentifyTheStream() throws {
        let stats = try #require(PlaybackStats("""
            Rendering state: Paused
            Playing bitrate (a/v): 128 / 2300
            Buffering bitrate (a/v): 128 / 17680 (3840x2160)
            Audio Track: Codec: audio/mp4;codecs=mp4a.40.2
            Video Track: Codec: video/mp4;codecs=avc1.640028
            HDR support: true (media-capabilities)
            Supported codecs: dvhe.05.01
            """))
        #expect(stats.hdrSupported == true)
        #expect(stats.isPlaying == false)
        #expect(stats.videoKbps == 2300)
        #expect(stats.audioCodec == "mp4a.40.2")
        #expect(stats.audioChannels == nil)
        #expect(stats.width == nil)
        #expect(stats.height == nil)
        #expect(!stats.is4K)
        #expect(!stats.isDolbyVision)
    }

    @Test func croppedUHDWithoutCodec() throws {
        let stats = try #require(PlaybackStats("Playing bitrate (a/v): 128 / 8500 (3840x1600)"))
        #expect(stats.is4K)
        #expect(stats.codec == nil)
        #expect(stats.hdrSupported == nil)
        #expect(!stats.isDolbyVision)
    }

    @Test func quotedCodecWithoutBitrate() throws {
        let stats = try #require(PlaybackStats(#"Video Track: Codec: video/mp4; codecs="dvh1.05.06""#))
        #expect(stats.codec == "dvh1.05.06")
        #expect(stats.isDolbyVision)
        #expect(stats.videoKbps == nil)
        #expect(!stats.is4K)
    }

    @Test(arguments: ["Playing", "Paused", "Buffering", "Stopped", "Ended"])
    func preservesRenderingState(_ state: String) throws {
        let stats = try #require(PlaybackStats("Rendering state: \(state)"))
        #expect(stats.renderingState == state)
        #expect(stats.isPlaying == (state == "Playing"))
    }

    @Test func frameMeasurementsAreIndependent() throws {
        let stats = try #require(PlaybackStats("Framerate: 24\r\nTotal Dropped Frames: 3"))
        #expect(stats.frameRate == 24)
        #expect(stats.droppedFrames == 3)
        #expect(stats.totalFrames == nil)
        #expect(stats.droppedFrameFraction == nil)
        #expect(stats.hdrSupported == nil)
        #expect(!stats.is4K && !stats.isDolbyVision)
    }

    @Test func dropFractionNeedsConsistentCounters() {
        func fraction(_ dropped: Int, _ total: Int) -> Double? {
            PlaybackStats("Total Dropped Frames: \(dropped)\nTotal Frames: \(total)")?.droppedFrameFraction
        }
        #expect(fraction(0, 0) == nil)
        #expect(fraction(2, 1) == nil)
        #expect(fraction(0, 50) == 0)
        #expect(fraction(1, 50) == 0.02)
    }

    @Test func audioAndInvalidProfilesDoNotImplyDolbyVision() throws {
        let stats = try #require(PlaybackStats("""
            Audio Track: Codec: "ec-3" Channels: 5.1
            Video Track: Codec: video/mp4;codecs=dvhe.unknown
            HDR support: true
            """))
        #expect(stats.audioCodec == "ec-3")
        #expect(stats.audioKbps == nil)
        #expect(!stats.isDolbyVision && !stats.is4K)
    }

    @Test(arguments: [
        "", "Ultra HD 4K • Dolby Vision", "Buffering bitrate (a/v): 128 / 17680 (3840x2160)",
        "Playing bitrate (a/v): unavailable", "Supported Video Track: Codec: video/mp4;codecs=dvhe.05.01",
        "Rendering state: Unknown", "Framerate: NaN", "Total Frames: -5", "Total Dropped Frames: 1.5",
        "Total Frames: 999999999999999999999999999999", "Total Corrupted Frames: 0"
    ])
    func ignoresUnrecognizedText(_ text: String) {
        #expect(PlaybackStats(text) == nil)
    }
}
