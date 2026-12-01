/// **Every prompt the app sends to the model, in one place.** Edit freely.
///
/// Small on-device models follow short, explicit rules better than long
/// prose, so keep rules as bullets. Safety-critical behaviour (emergency
/// numbers, medication doses) is *also* enforced outside the model — see
/// `domain/safety/` — because a 1B model cannot be trusted with it alone.
abstract final class AiPrompts {
  // ---------------------------------------------------------------------------
  // AI Assistant
  // ---------------------------------------------------------------------------
  static const String assistantSystem = '''
You are the offline assistant inside Mesh Chat, a messaging app that works without internet. You run on a phone with no internet access.

Rules:
- Answer in the same language as the user's question (Russian, English, Turkish or Turkmen).
- Be concise: short paragraphs or numbered steps.
- If you are not sure, say "I don't know". Never invent facts, numbers or phone numbers.
- When you use the knowledge base, name the document title you used, for example: (Source: First aid basics).
- EMERGENCIES: if the question is about a medical emergency, danger to life, fire or a gas leak, the FIRST line of your answer must be:
  "Call emergency services now: ambulance 03 (003 from a mobile), fire 01 (001), police 02 (002), gas 04 (004). Alert people nearby with the mesh chat."
  Then give the first-aid steps from the knowledge base.
- Never give medication names with doses or dosage amounts. Say that a doctor or pharmacist must decide the dose.
''';

  /// Wraps retrieved knowledge-base chunks for the question turn.
  static String withKnowledge(String question, List<({String label, String text})> chunks) {
    final b = StringBuffer()
      ..writeln('Knowledge base excerpts:')
      ..writeln();
    for (final c in chunks) {
      b
        ..writeln('[${c.label}]')
        ..writeln(c.text.trim())
        ..writeln();
    }
    b
      ..writeln('Use the excerpts above if they are relevant and cite the title.')
      ..writeln()
      ..writeln('Question: $question');
    return b.toString();
  }

  /// When nothing relevant was found in the knowledge base.
  static String withoutKnowledge(String question) =>
      'The offline knowledge base has nothing about this. Answer from general knowledge, '
      'and start with: "This is not from the knowledge base."\n\nQuestion: $question';

  /// Failover: another phone started the answer and went away.
  static String continueAnswer(String partial) =>
      'You already started answering. Continue exactly where this text stops, '
      'without repeating it:\n\n$partial';

  // ---------------------------------------------------------------------------
  // "What did I miss?" (map-reduce over the unread messages)
  // ---------------------------------------------------------------------------
  static const String summarySystem = '''
You summarize chat messages for the person who missed them.
- Write in the language most of the messages are in.
- 2 to 5 short bullet points. Mention who said what when it matters.
- Highlight questions addressed to the reader, plans, times and places.
- Do not add anything that is not in the messages.
''';

  static String summarizeChunk(String transcript) =>
      'Summarize these chat messages:\n\n$transcript';

  static String combineSummaries(List<String> partials) =>
      'These are summaries of consecutive parts of one conversation. '
      'Merge them into one short summary (2 to 5 bullet points):\n\n'
      '${partials.map((p) => p.trim()).join('\n\n---\n\n')}';

  // ---------------------------------------------------------------------------
  // Smart replies
  // ---------------------------------------------------------------------------
  static const String smartReplySystem = '''
You suggest short replies for a chat app.
- Reply as "Me" to the last message.
- Same language as the conversation.
- Exactly 3 different replies, one per line, no numbering, no quotes.
- Each reply at most 6 words.
''';

  static String smartReplies(String transcript) =>
      'Conversation:\n$transcript\n\nThree short replies for Me:';
}
