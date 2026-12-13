// Recognizes an account that has run out of money, as opposed to a rate limit.
//
// Run v2-rated-2 (2026-12-13) lost 265 games to this: Google's prepaid
// credits ran out (HTTP 402, "Your prepayment credits are depleted"), then
// OpenAI's ("You have no credits remaining", with no insufficient_quota
// code). Neither was recognized, so the runner went on starting games and
// voided them one by one instead of stopping and listing them as unplayed.
//
// A rate limit must NOT match: Gemini's ordinary 429 also says "You exceeded
// your current quota", and that one clears by waiting.

/// True when an HTTP error says the account has no credits left — a failure
/// that will not clear by retrying.
bool isOutOfCredits(int? statusCode, String message) {
  if (statusCode == 402) return true; // Payment Required
  final m = message.toLowerCase();
  return m.contains('insufficient_quota') ||
      m.contains('credits are depleted') ||
      m.contains('no credits remaining');
}
