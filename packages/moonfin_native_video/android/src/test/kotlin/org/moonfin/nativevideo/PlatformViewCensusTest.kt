package org.moonfin.nativevideo

import org.junit.Assert.assertEquals
import org.junit.Test

class PlatformViewCensusTest {

    @Test
    fun `no views reads as none`() {
        assertEquals("none", describeViews(emptyMap()))
    }

    @Test
    fun `kinds come out in name order with a count past one`() {
        assertEquals(
            "media3-main,media3-preview*2",
            describeViews(mapOf("media3-preview" to 2, "media3-main" to 1)),
        )
    }

    @Test
    fun `the formats being decoded read short`() {
        assertEquals("hevc", shortCodec("video/hevc"))
        assertEquals("dts.hd", shortCodec("audio/vnd.dts.hd"))
        assertEquals(" v=hevc a=eac3/ff", describeMedia("hevc", "eac3", "ffmpegLib"))
        assertEquals(" a=ac3", describeMedia("", "ac3", "c2.android.ac3.decoder"))
        assertEquals("", describeMedia("", "", ""))
    }

    @Test
    fun `the video decoder reads short`() {
        assertEquals("mtk.avc", shortDecoder("OMX.MTK.VIDEO.DECODER.AVC"))
        assertEquals("mtk.hevc", shortDecoder("c2.mtk.hevc.decoder"))
        assertEquals("", shortDecoder(null))
        assertEquals(" v=h264/mtk.avc a=aac", describeMedia("h264", "aac", "c2.android.aac.decoder", "mtk.avc"))
        assertEquals(" v=?/mtk.avc", describeMedia("", "", "", "mtk.avc"))
    }

    @Test
    fun `the stage says whether the picture had come`() {
        assertEquals(" s=att", describeStage("buffering", picture = false))
        assertEquals(" s=buf", describeStage("buffering", picture = true))
        assertEquals(" s=ok", describeStage("ready", picture = true))
        assertEquals(" s=pret", describeStage("ready", picture = false))
        assertEquals(" s=fin", describeStage("ended", picture = true))
        assertEquals("", describeStage("", picture = false))
    }

    @Test
    fun `a full summary still fits what Android keeps`() {
        val summary = "hc=media3-main" +
            describeMedia("h264", "aac", "", shortDecoder("OMX.MTK.VIDEO.DECODER.AVC")) +
            describeStage("buffering", picture = false) + " route=/player/iptv"
        assertEquals("hc=media3-main v=h264/mtk.avc a=aac s=att route=/player/iptv", summary)
        assert(summary.toByteArray().size <= 128)
    }
}
