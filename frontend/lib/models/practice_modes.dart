class ScenarioPrompt {
  const ScenarioPrompt({
    required this.id,
    required this.title,
    required this.kind,
    required this.prompt,
    required this.guidingQuestion,
    this.imageUrl,
  });

  final String id, title, kind, prompt, guidingQuestion;
  final String? imageUrl;

  factory ScenarioPrompt.fromJson(Map<String, dynamic> json) => ScenarioPrompt(
    id: json['id'] as String,
    title: json['title'] as String,
    kind: json['kind'] as String,
    prompt: json['prompt'] as String,
    guidingQuestion: json['guiding_question'] as String,
    imageUrl: json['image_url'] as String?,
  );
}

class ScenarioEvaluation {
  final String? sessionId;
  const ScenarioEvaluation({
    this.sessionId,
    required this.promptId,
    required this.transcript,
    required this.wpm,
    required this.fillerCount,
    required this.fluencyScore,
    required this.relevanceScore,
    required this.overallScore,
    required this.feedback,
  });

  final String promptId, transcript;
  final double wpm;
  final int fillerCount, fluencyScore, relevanceScore, overallScore;
  final List<String> feedback;

  factory ScenarioEvaluation.fromJson(Map<String, dynamic> json) {
    final fluency = json['fluency'] as Map<String, dynamic>;
    return ScenarioEvaluation(
      sessionId: json['session_id'] as String?,
      promptId: json['prompt_id'] as String,
      transcript: json['transcript'] as String,
      wpm: (fluency['wpm'] as num).toDouble(),
      fillerCount: (fluency['filler_count'] as num).toInt(),
      fluencyScore: (json['fluency_score'] as num).toInt(),
      relevanceScore: (json['relevance_score'] as num).toInt(),
      overallScore: (json['overall_score'] as num).toInt(),
      feedback: List<String>.from(json['feedback'] as List),
    );
  }
}

class ReadingPassage {
  const ReadingPassage({
    required this.id,
    required this.title,
    required this.difficulty,
    required this.text,
  });

  final String id, title, difficulty, text;

  factory ReadingPassage.fromJson(Map<String, dynamic> json) => ReadingPassage(
    id: json['id'] as String,
    title: json['title'] as String,
    difficulty: json['difficulty'] as String,
    text: json['text'] as String,
  );
}

class ComparedWord {
  const ComparedWord({
    required this.targetWord,
    required this.status,
    this.heardWord,
  });

  final String targetWord, status;
  final String? heardWord;

  factory ComparedWord.fromJson(Map<String, dynamic> json) => ComparedWord(
    targetWord: json['target_word'] as String,
    status: json['status'] as String,
    heardWord: json['heard_word'] as String?,
  );
}

class ReadingEvaluation {
  final String? sessionId;
  const ReadingEvaluation({
    this.sessionId,
    required this.passageId,
    required this.transcript,
    required this.words,
    required this.extraWords,
    required this.accuracyPercent,
    required this.wpm,
    required this.mispronouncedCount,
    required this.missedWordCount,
    required this.totalIssueCount,
  });

  final String? passageId;
  final String transcript;
  final List<ComparedWord> words;
  final List<String> extraWords;
  final double accuracyPercent, wpm;
  final int mispronouncedCount, missedWordCount, totalIssueCount;

  factory ReadingEvaluation.fromJson(Map<String, dynamic> json) =>
      ReadingEvaluation(
        sessionId: json['session_id'] as String?,
        passageId: json['passage_id'] as String?,
        transcript: json['transcript'] as String,
        words: (json['words'] as List)
            .map((word) => ComparedWord.fromJson(word as Map<String, dynamic>))
            .toList(),
        extraWords: List<String>.from(json['extra_words'] as List),
        accuracyPercent: (json['accuracy_percent'] as num).toDouble(),
        wpm: (json['wpm'] as num).toDouble(),
        mispronouncedCount: (json['mispronounced_count'] as num).toInt(),
        missedWordCount: (json['missed_word_count'] as num).toInt(),
        totalIssueCount: (json['total_issue_count'] as num).toInt(),
      );
}
