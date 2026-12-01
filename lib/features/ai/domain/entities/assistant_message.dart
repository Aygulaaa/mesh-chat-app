import 'package:equatable/equatable.dart';

enum AssistantRole { user, assistant }

enum AnswerStatus { streaming, done, stopped, failed }

/// A knowledge-base source shown as a chip under an answer.
class SourceRef extends Equatable {
  const SourceRef({
    required this.chunkId,
    required this.title,
    required this.section,
  });

  final String chunkId;
  final String title;
  final String section;

  String get label => section.isEmpty || section == title ? title : '$title › $section';

  @override
  List<Object?> get props => [chunkId];
}

/// One bubble in the AI Assistant conversation (kept separate from human
/// chats, stored only on this phone).
class AssistantMessage extends Equatable {
  const AssistantMessage({
    required this.id,
    required this.role,
    required this.text,
    required this.createdAt,
    this.status = AnswerStatus.done,
    this.sources = const [],
    this.fromKnowledgeBase = false,
    this.emergency = false,
    this.doseWarning = false,
    this.servedBy,
    this.notice,
    this.error,
  });

  final String id;
  final AssistantRole role;
  final String text;
  final DateTime createdAt;
  final AnswerStatus status;
  final List<SourceRef> sources;

  /// `false` + no sources = answered from general knowledge; the UI says so.
  final bool fromKnowledgeBase;

  /// The question looked like an emergency: the UI shows the emergency
  /// numbers above the answer, whatever the model wrote.
  final bool emergency;

  /// The answer mentions something that looks like a medication dose.
  final bool doseWarning;

  /// `null` = this phone; otherwise the nearby phone's name.
  final String? servedBy;

  /// e.g. "Switched to Aygul's phone" after a failover.
  final String? notice;
  final String? error;

  bool get isUser => role == AssistantRole.user;
  bool get isStreaming => status == AnswerStatus.streaming;

  AssistantMessage copyWith({
    String? text,
    AnswerStatus? status,
    List<SourceRef>? sources,
    bool? fromKnowledgeBase,
    bool? emergency,
    bool? doseWarning,
    String? servedBy,
    String? notice,
    String? error,
    bool clearNotice = false,
  }) =>
      AssistantMessage(
        id: id,
        role: role,
        text: text ?? this.text,
        createdAt: createdAt,
        status: status ?? this.status,
        sources: sources ?? this.sources,
        fromKnowledgeBase: fromKnowledgeBase ?? this.fromKnowledgeBase,
        emergency: emergency ?? this.emergency,
        doseWarning: doseWarning ?? this.doseWarning,
        servedBy: servedBy ?? this.servedBy,
        notice: clearNotice ? null : (notice ?? this.notice),
        error: error ?? this.error,
      );

  @override
  List<Object?> get props => [
        id,
        text,
        status,
        sources,
        fromKnowledgeBase,
        emergency,
        doseWarning,
        servedBy,
        notice,
        error,
      ];
}
