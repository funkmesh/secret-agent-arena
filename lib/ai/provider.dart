// Pure-Dart LLM provider abstraction. Concrete providers live in providers/.

/// Role of a chat message in a provider-agnostic conversation.
enum ChatRole { system, user, assistant }

class ChatMessage {
  final ChatRole role;
  final String content;
  const ChatMessage(this.role, this.content);

  const ChatMessage.system(this.content) : role = ChatRole.system;
  const ChatMessage.user(this.content) : role = ChatRole.user;
  const ChatMessage.assistant(this.content) : role = ChatRole.assistant;
}

/// The model answered, but with nothing usable — as opposed to the provider
/// being unreachable, rate-limited or misconfigured.
enum ModelFault {
  /// Hit the output-token limit before producing an answer.
  truncated,

  /// Declined to answer.
  refused,

  /// Returned no content at all.
  empty,
}

/// Thrown when a provider call fails (network, auth, bad response, ...).
class LlmException implements Exception {
  final String message;
  final int? statusCode;

  /// Set when the failure is the MODEL's (see [ModelFault]) rather than the
  /// provider's. Null — the default — means a provider/transport failure,
  /// which is how every existing caller is treated.
  final ModelFault? modelFault;

  LlmException(this.message, {this.statusCode, this.modelFault});

  @override
  String toString() =>
      'LlmException: $message${statusCode != null ? ' (HTTP $statusCode)' : ''}';
}

/// A model reply, split into the answer text and (when available) the model's
/// chain-of-thought.
///
/// Reasoning models (e.g. local Gemma/DeepSeek via LM Studio, Anthropic
/// extended thinking, Gemini "thought" parts) emit their deliberation in a
/// separate channel — `reasoning_content`, `thinking` blocks, etc. Keeping it
/// distinct lets agents parse the final answer from [content] while debug mode
/// surfaces the [reasoning]. [raw] is the untouched response body for logging.
class LlmResponse {
  /// The user-visible answer text. May be empty if a reasoning model spent its
  /// whole token budget thinking — in that case [reasoning] usually holds a
  /// usable answer.
  final String content;

  /// The model's chain-of-thought, if the provider exposes one.
  final String? reasoning;

  /// The raw response payload, for debugging/logging.
  final String raw;

  /// Tokens billed for this call, when the provider reports them. Output
  /// includes any reasoning tokens. Null means "not reported", never zero.
  final int? inputTokens;
  final int? outputTokens;

  /// How many of [inputTokens] the provider read from its prompt cache, and
  /// how many it wrote to it. Both are INCLUDED in [inputTokens]; providers
  /// bill them at their own rates. Null means "not reported".
  final int? cachedInputTokens;
  final int? cacheWriteTokens;

  /// The processing tier the provider says it used (`default`, `flex`, …),
  /// when it says.
  final String? serviceTier;

  /// The model id the provider says answered, when it says. A request names a
  /// model by an id that may be an alias; this is what the alias resolved to.
  final String? servedModel;

  /// The tier the call that produced this reply was SENT on, when the caller
  /// chose between tiers (the eval harness's discounted runs): `standard` for
  /// a call that fell back or was sent straight to standard. Unlike
  /// [serviceTier] this does not depend on the provider saying anything.
  final String? sentTier;

  const LlmResponse({
    required this.content,
    this.reasoning,
    this.raw = '',
    this.inputTokens,
    this.outputTokens,
    this.cachedInputTokens,
    this.cacheWriteTokens,
    this.serviceTier,
    this.servedModel,
    this.sentTier,
  });

  /// This reply, marked as sent on [tier].
  LlmResponse sentOn(String tier) => LlmResponse(
        content: content,
        reasoning: reasoning,
        raw: raw,
        inputTokens: inputTokens,
        outputTokens: outputTokens,
        cachedInputTokens: cachedInputTokens,
        cacheWriteTokens: cacheWriteTokens,
        serviceTier: serviceTier,
        servedModel: servedModel,
        sentTier: tier,
      );
}

/// Rough token estimate for a string (~4 chars/token for English), plus a small
/// per-message overhead. Good enough to keep requests inside a context window
/// without bundling a real tokenizer.
int estimateTokens(String text) => (text.length / 4).ceil();

/// Caps the requested completion budget so that prompt + completion fit inside
/// [contextTokens]. Returns [requested] unchanged when there is no limit or
/// plenty of room; never returns below a small floor so a constrained answer
/// can still be produced.
int? fitMaxTokens(
  List<ChatMessage> messages,
  int? requested,
  int? contextTokens,
) {
  if (contextTokens == null) return requested;
  const perMessageOverhead = 4;
  const safetyMargin = 48;
  const floor = 256;
  final promptTokens = messages.fold<int>(
      0, (sum, m) => sum + estimateTokens(m.content) + perMessageOverhead);
  final room = contextTokens - promptTokens - safetyMargin;
  final cap = room < floor ? floor : room;
  if (requested == null) return cap;
  return requested < cap ? requested : cap;
}

/// A pluggable large-language-model backend.
///
/// Implementations wrap a specific wire protocol (OpenAI-compatible, Anthropic,
/// Google) but expose one uniform call so agents and the UI never branch on the
/// provider kind.
abstract class LlmProvider {
  /// Human-readable name for logs/UI (e.g. "OpenAI · gpt-4o").
  String get displayName;

  /// Sends [messages] and returns the model's reply, split into answer text and
  /// (when available) chain-of-thought. See [LlmResponse].
  ///
  /// When [jsonSchema] is given, the provider requests structured output
  /// constrained to that JSON Schema (OpenAI-compatible `response_format`,
  /// Gemini JSON mode). This is essential for small local reasoning models,
  /// which otherwise ramble in their chain-of-thought and never emit an answer.
  /// Providers that cannot constrain output ignore it and rely on the prompt.
  ///
  /// Throws [LlmException] on failure.
  Future<LlmResponse> complete(
    List<ChatMessage> messages, {
    double? temperature,
    int? maxTokens,
    Map<String, dynamic>? jsonSchema,
    String schemaName = 'response',
  });
}
