enum TogetherMode { videoTogether, piliSync }

TogetherMode resolveTogetherMode(Object? value) =>
    value == TogetherMode.piliSync.name
    ? TogetherMode.piliSync
    : TogetherMode.videoTogether;
