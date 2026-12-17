abstract final class FinalSaveCredits {
  static const limit = 15;

  static bool shouldWarn(int used) => used / limit > 0.70;
}

class FinalSaveLimitReached implements Exception {
  const FinalSaveLimitReached();
}
