import '../../data/local/app_database.dart';

/// Tracks genuine positive shopper engagement so review/feedback prompts are
/// only shown after value is delivered (never on first launch).
class FeedbackPromptTracker {
  const FeedbackPromptTracker(this._database);

  final AppDatabase _database;
  static const _positiveActionsKey = 'positive_action_count';
  static const _promptShownKey = 'feedback_prompt_shown';

  Future<bool> recordPositiveActionAndShouldPrompt() async {
    final alreadyShown =
        await _database.readPreference(_promptShownKey) == 'true';
    if (alreadyShown) return false;
    final raw = await _database.readPreference(_positiveActionsKey);
    final nextCount = (int.tryParse(raw ?? '') ?? 0) + 1;
    await _database.writePreference(_positiveActionsKey, '$nextCount');
    if (nextCount >= 2) {
      await _database.writePreference(_promptShownKey, 'true');
      return true;
    }
    return false;
  }
}
