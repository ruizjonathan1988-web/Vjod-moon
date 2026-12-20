class WebPlaybackCapabilities {
  const WebPlaybackCapabilities({
    required this.supportsAvc,
    required this.supportsAvcHigh10,
    required this.avcMainLevel,
    required this.avcHigh10Level,
    required this.supportsHevc,
    required this.supportsHevcMain10,
    required this.hevcMainLevel,
    required this.supportsHevcDolbyVision,
    required this.supportsHevcDolbyVisionEl,
    required this.supportsHevcHdr10,
    required this.supportsHevcHdr10Plus,
    required this.supportsAv1,
    required this.supportsAv1Main10,
    required this.supportsAv1DolbyVision,
    required this.supportsAv1Hdr10,
    required this.supportsAv1Hdr10Plus,
    required this.supportsVc1,
    required this.maxResolutionAvcWidth,
    required this.maxResolutionAvcHeight,
    required this.maxResolutionHevcWidth,
    required this.maxResolutionHevcHeight,
    required this.maxResolutionAv1Width,
    required this.maxResolutionAv1Height,
    required this.maxResolutionVc1Width,
    required this.maxResolutionVc1Height,
    required this.supportsDvProfile5,
    required this.supportsDvProfile7,
    required this.supportsDvProfile8,
    required this.knownHevcDoviHdr10PlusBug,
    required this.canDecodeAc3,
    required this.canDecodeEac3,
    required this.canDecodeDts,
    required this.canDecodeDtsHd,
    required this.canDecodeTrueHd,
    required this.canDecodeFlac,
    required this.maxPcmChannels,
    required this.supportsVp8,
    required this.supportsVp9,
    required this.canPlayMkv,
    required this.canPlayHls,
    required this.canPlayNativeHls,
    required this.canPlayNativeHlsInFmp4,
    required this.canDecodeAc3InHls,
    required this.canDecodeMp3InHls,
    required this.canDecodeOpus,
    required this.canDecodeAlac,
    required this.isSafari,
    required this.isFirefox,
    required this.isChrome,
    required this.isEdgeChromium,
    required this.isWindows,
    required this.isMacOS,
    required this.isIOS,
    required this.iOSMajorVersion,
    required this.isAndroid,
    required this.isMobile,
    required this.browserMajorVersion,
    required this.maxStreamingBitrate,
  });

  final bool supportsAvc;
  final bool supportsAvcHigh10;
  final int avcMainLevel;
  final int avcHigh10Level;
  final bool supportsHevc;
  final bool supportsHevcMain10;
  final int hevcMainLevel;
  final bool supportsHevcDolbyVision;
  final bool supportsHevcDolbyVisionEl;
  final bool supportsHevcHdr10;
  final bool supportsHevcHdr10Plus;
  final bool supportsAv1;
  final bool supportsAv1Main10;
  final bool supportsAv1DolbyVision;
  final bool supportsAv1Hdr10;
  final bool supportsAv1Hdr10Plus;
  final bool supportsVc1;
  final int maxResolutionAvcWidth;
  final int maxResolutionAvcHeight;
  final int maxResolutionHevcWidth;
  final int maxResolutionHevcHeight;
  final int maxResolutionAv1Width;
  final int maxResolutionAv1Height;
  final int maxResolutionVc1Width;
  final int maxResolutionVc1Height;
  final bool supportsDvProfile5;
  final bool supportsDvProfile7;
  final bool supportsDvProfile8;
  final bool knownHevcDoviHdr10PlusBug;
  final bool canDecodeAc3;
  final bool canDecodeEac3;
  final bool canDecodeDts;
  final bool canDecodeDtsHd;
  final bool canDecodeTrueHd;
  final bool canDecodeFlac;
  final int maxPcmChannels;
  final bool supportsVp8;
  final bool supportsVp9;
  final bool canPlayMkv;
  final bool canPlayHls;
  final bool canPlayNativeHls;
  final bool canPlayNativeHlsInFmp4;
  final bool canDecodeAc3InHls;
  final bool canDecodeMp3InHls;
  final bool canDecodeOpus;
  final bool canDecodeAlac;
  final bool isSafari;
  final bool isFirefox;
  final bool isChrome;
  final bool isEdgeChromium;
  final bool isWindows;
  final bool isMacOS;
  final bool isIOS;
  final int iOSMajorVersion;
  final bool isAndroid;
  final bool isMobile;
  final int browserMajorVersion;
  final int maxStreamingBitrate;

  WebPlaybackCapabilities copyWith({
    bool? supportsAvc,
    bool? supportsAvcHigh10,
    int? avcMainLevel,
    int? avcHigh10Level,
    bool? supportsHevc,
    bool? supportsHevcMain10,
    int? hevcMainLevel,
    bool? supportsHevcDolbyVision,
    bool? supportsHevcDolbyVisionEl,
    bool? supportsHevcHdr10,
    bool? supportsHevcHdr10Plus,
    bool? supportsAv1,
    bool? supportsAv1Main10,
    bool? supportsAv1DolbyVision,
    bool? supportsAv1Hdr10,
    bool? supportsAv1Hdr10Plus,
    bool? supportsVc1,
    int? maxResolutionAvcWidth,
    int? maxResolutionAvcHeight,
    int? maxResolutionHevcWidth,
    int? maxResolutionHevcHeight,
    int? maxResolutionAv1Width,
    int? maxResolutionAv1Height,
    int? maxResolutionVc1Width,
    int? maxResolutionVc1Height,
    bool? supportsDvProfile5,
    bool? supportsDvProfile7,
    bool? supportsDvProfile8,
    bool? knownHevcDoviHdr10PlusBug,
    bool? canDecodeAc3,
    bool? canDecodeEac3,
    bool? canDecodeDts,
    bool? canDecodeDtsHd,
    bool? canDecodeTrueHd,
    bool? canDecodeFlac,
    int? maxPcmChannels,
    bool? supportsVp8,
    bool? supportsVp9,
    bool? canPlayMkv,
    bool? canPlayHls,
    bool? canPlayNativeHls,
    bool? canPlayNativeHlsInFmp4,
    bool? canDecodeAc3InHls,
    bool? canDecodeMp3InHls,
    bool? canDecodeOpus,
    bool? canDecodeAlac,
    bool? isSafari,
    bool? isFirefox,
    bool? isChrome,
    bool? isEdgeChromium,
    bool? isWindows,
    bool? isMacOS,
    bool? isIOS,
    int? iOSMajorVersion,
    bool? isAndroid,
    bool? isMobile,
    int? browserMajorVersion,
    int? maxStreamingBitrate,
  }) {
    return WebPlaybackCapabilities(
      supportsAvc: supportsAvc ?? this.supportsAvc,
      supportsAvcHigh10: supportsAvcHigh10 ?? this.supportsAvcHigh10,
      avcMainLevel: avcMainLevel ?? this.avcMainLevel,
      avcHigh10Level: avcHigh10Level ?? this.avcHigh10Level,
      supportsHevc: supportsHevc ?? this.supportsHevc,
      supportsHevcMain10: supportsHevcMain10 ?? this.supportsHevcMain10,
      hevcMainLevel: hevcMainLevel ?? this.hevcMainLevel,
      supportsHevcDolbyVision: supportsHevcDolbyVision ?? this.supportsHevcDolbyVision,
      supportsHevcDolbyVisionEl: supportsHevcDolbyVisionEl ?? this.supportsHevcDolbyVisionEl,
      supportsHevcHdr10: supportsHevcHdr10 ?? this.supportsHevcHdr10,
      supportsHevcHdr10Plus: supportsHevcHdr10Plus ?? this.supportsHevcHdr10Plus,
      supportsAv1: supportsAv1 ?? this.supportsAv1,
      supportsAv1Main10: supportsAv1Main10 ?? this.supportsAv1Main10,
      supportsAv1DolbyVision: supportsAv1DolbyVision ?? this.supportsAv1DolbyVision,
      supportsAv1Hdr10: supportsAv1Hdr10 ?? this.supportsAv1Hdr10,
      supportsAv1Hdr10Plus: supportsAv1Hdr10Plus ?? this.supportsAv1Hdr10Plus,
      supportsVc1: supportsVc1 ?? this.supportsVc1,
      maxResolutionAvcWidth: maxResolutionAvcWidth ?? this.maxResolutionAvcWidth,
      maxResolutionAvcHeight: maxResolutionAvcHeight ?? this.maxResolutionAvcHeight,
      maxResolutionHevcWidth: maxResolutionHevcWidth ?? this.maxResolutionHevcWidth,
      maxResolutionHevcHeight: maxResolutionHevcHeight ?? this.maxResolutionHevcHeight,
      maxResolutionAv1Width: maxResolutionAv1Width ?? this.maxResolutionAv1Width,
      maxResolutionAv1Height: maxResolutionAv1Height ?? this.maxResolutionAv1Height,
      maxResolutionVc1Width: maxResolutionVc1Width ?? this.maxResolutionVc1Width,
      maxResolutionVc1Height: maxResolutionVc1Height ?? this.maxResolutionVc1Height,
      supportsDvProfile5: supportsDvProfile5 ?? this.supportsDvProfile5,
      supportsDvProfile7: supportsDvProfile7 ?? this.supportsDvProfile7,
      supportsDvProfile8: supportsDvProfile8 ?? this.supportsDvProfile8,
      knownHevcDoviHdr10PlusBug: knownHevcDoviHdr10PlusBug ?? this.knownHevcDoviHdr10PlusBug,
      canDecodeAc3: canDecodeAc3 ?? this.canDecodeAc3,
      canDecodeEac3: canDecodeEac3 ?? this.canDecodeEac3,
      canDecodeDts: canDecodeDts ?? this.canDecodeDts,
      canDecodeDtsHd: canDecodeDtsHd ?? this.canDecodeDtsHd,
      canDecodeTrueHd: canDecodeTrueHd ?? this.canDecodeTrueHd,
      canDecodeFlac: canDecodeFlac ?? this.canDecodeFlac,
      maxPcmChannels: maxPcmChannels ?? this.maxPcmChannels,
      supportsVp8: supportsVp8 ?? this.supportsVp8,
      supportsVp9: supportsVp9 ?? this.supportsVp9,
      canPlayMkv: canPlayMkv ?? this.canPlayMkv,
      canPlayHls: canPlayHls ?? this.canPlayHls,
      canPlayNativeHls: canPlayNativeHls ?? this.canPlayNativeHls,
      canPlayNativeHlsInFmp4: canPlayNativeHlsInFmp4 ?? this.canPlayNativeHlsInFmp4,
      canDecodeAc3InHls: canDecodeAc3InHls ?? this.canDecodeAc3InHls,
      canDecodeMp3InHls: canDecodeMp3InHls ?? this.canDecodeMp3InHls,
      canDecodeOpus: canDecodeOpus ?? this.canDecodeOpus,
      canDecodeAlac: canDecodeAlac ?? this.canDecodeAlac,
      isSafari: isSafari ?? this.isSafari,
      isFirefox: isFirefox ?? this.isFirefox,
      isChrome: isChrome ?? this.isChrome,
      isEdgeChromium: isEdgeChromium ?? this.isEdgeChromium,
      isWindows: isWindows ?? this.isWindows,
      isMacOS: isMacOS ?? this.isMacOS,
      isIOS: isIOS ?? this.isIOS,
      iOSMajorVersion: iOSMajorVersion ?? this.iOSMajorVersion,
      isAndroid: isAndroid ?? this.isAndroid,
      isMobile: isMobile ?? this.isMobile,
      browserMajorVersion: browserMajorVersion ?? this.browserMajorVersion,
      maxStreamingBitrate: maxStreamingBitrate ?? this.maxStreamingBitrate,
    );
  }

  static const WebPlaybackCapabilities conservative = WebPlaybackCapabilities(
    supportsAvc: false,
    supportsAvcHigh10: false,
    avcMainLevel: 0,
    avcHigh10Level: 0,
    supportsHevc: false,
    supportsHevcMain10: false,
    hevcMainLevel: 0,
    supportsHevcDolbyVision: false,
    supportsHevcDolbyVisionEl: false,
    supportsHevcHdr10: false,
    supportsHevcHdr10Plus: false,
    supportsAv1: false,
    supportsAv1Main10: false,
    supportsAv1DolbyVision: false,
    supportsAv1Hdr10: false,
    supportsAv1Hdr10Plus: false,
    supportsVc1: false,
    maxResolutionAvcWidth: 0,
    maxResolutionAvcHeight: 0,
    maxResolutionHevcWidth: 0,
    maxResolutionHevcHeight: 0,
    maxResolutionAv1Width: 0,
    maxResolutionAv1Height: 0,
    maxResolutionVc1Width: 0,
    maxResolutionVc1Height: 0,
    supportsDvProfile5: false,
    supportsDvProfile7: false,
    supportsDvProfile8: false,
    knownHevcDoviHdr10PlusBug: false,
    canDecodeAc3: false,
    canDecodeEac3: false,
    canDecodeDts: false,
    canDecodeDtsHd: false,
    canDecodeTrueHd: false,
    canDecodeFlac: false,
    maxPcmChannels: 2,
    supportsVp8: false,
    supportsVp9: false,
    canPlayMkv: false,
    canPlayHls: false,
    canPlayNativeHls: false,
    canPlayNativeHlsInFmp4: false,
    canDecodeAc3InHls: false,
    canDecodeMp3InHls: false,
    canDecodeOpus: false,
    canDecodeAlac: false,
    isSafari: false,
    isFirefox: false,
    isChrome: false,
    isEdgeChromium: false,
    isWindows: false,
    isMacOS: false,
    isIOS: false,
    iOSMajorVersion: 0,
    isAndroid: false,
    isMobile: false,
    browserMajorVersion: 0,
    maxStreamingBitrate: 120000000,
  );
}
