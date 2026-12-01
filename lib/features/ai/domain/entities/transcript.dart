import 'package:equatable/equatable.dart';

/// One chat message as the AI sees it. The app layer maps chat messages to
/// these, so the AI feature never touches chat entities or storage — and
/// these lines only ever go to the on-device model (docs/ai/PLAN.md §0).
class TranscriptLine extends Equatable {
  const TranscriptLine({
    required this.fromMe,
    required this.author,
    required this.text,
    required this.at,
  });

  final bool fromMe;
  final String author;
  final String text;
  final DateTime at;

  String get formatted => '${fromMe ? 'Me' : author}: $text';

  @override
  List<Object?> get props => [fromMe, author, text, at];
}
