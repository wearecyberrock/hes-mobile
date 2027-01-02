import 'nudges.dart';
import 'pulse.dart';

/// HOW HES TALKS: how loud, how much, and how hard it pushes. Each one is the player's choice, or "auto": then HES
/// decides from what it counts (how they follow through, the hour, quiet hours). Kept in `ext['manner']`.
class Manner {
  final Map<String, dynamic> ext;
  final DateTime now;
  Manner(this.ext, this.now);

  static const choices = {
    'loudness': ['auto', 'normal', 'loud', 'max'],
    'talk': ['auto', 'short', 'normal', 'chatty'],
    'push': ['auto', 'soft', 'normal', 'hard'],
  };

  Map<String, dynamic> get _m => (ext['manner'] as Map?)?.cast<String, dynamic>() ?? const {};
  String chosen(String key) => choices[key]!.contains(_m[key]) ? '${_m[key]}' : 'auto';

  /// Null when it is kept, else what it can be.
  String? choose(String key, String value) {
    if (!choices[key]!.contains(value)) return '$key is ${choices[key]!.join(', ')}.';
    ext['manner'] = {..._m, key: value};
    return null;
  }

  bool get _quiet => Nudges(ext).quiet(now);
  late final PulseState _pulse = Pulse(ext, now).state;

  /// Slipping or down for days: HES pushes harder. Doing better than their normal: it lets go a little.
  String get push => switch (chosen('push')) {
        'auto' => switch (_pulse) { PulseState.slipping || PulseState.down => 'hard', PulseState.rising => 'soft', _ => 'normal' },
        final x => x,
      };

  String get talk => switch (chosen('talk')) { 'auto' => _quiet ? 'short' : 'chatty', final x => x };

  String get loudness => switch (chosen('loudness')) { 'auto' => _quiet ? 'normal' : push == 'hard' ? 'max' : 'loud', final x => x };

  /// How much louder the voice itself is made, in decibels.
  int get gain => const {'normal': 0, 'loud': 5, 'max': 9}[loudness]!;

  /// The media volume (0 to 100) to speak at, when it stands lower. Null = leave it. Never into headphones.
  int? volumeFor({required int? at, required bool headphones}) {
    final want = const {'normal': 0, 'loud': 80, 'max': 100}[loudness]!;
    return headphones || at == null || at >= want ? null : want;
  }

  /// Minutes before HES may push again: the same "eat and do your push-ups" under every answer is only noise.
  int get _rest => const {'hard': 30, 'normal': 60, 'soft': 180}[push]!;
  bool get mayPush => now.millisecondsSinceEpoch - ((_m['pushedAt'] as num?) ?? 0) >= _rest * 60000;

  /// HES answered: when it was free to push, its next push waits.
  void answered() {
    if (mayPush) ext['manner'] = {..._m, 'pushedAt': now.millisecondsSinceEpoch};
  }

  int get words => const {'short': 40, 'normal': 80, 'chatty': 170}[talk]!;

  /// For the prompt.
  String brief() => 'HOW TO TALK NOW: at most $words words. ${switch (talk) {
        'short' => 'Just the answer.',
        'chatty' => 'Be good company, not a notice board: answer first, then what you notice in their day or numbers, what you think of it, and sometimes a question. A plain order still gets one short line.',
        _ => 'The answer and the next step.',
      }} ${!mayPush ? 'DO NOT PUSH IN THIS ANSWER: you did a short while ago. Say nothing about meals, penalties, quests or what is still open, unless they ask about it.' : switch (push) {
        'hard' => 'PUSH HARD: be direct and firm, name what they said they would do and have not done, with the numbers, take no excuse twice, and ask for one thing now. Never insult or shame them, and drop it at once when they are sick, sad or overwhelmed.',
        'soft' => 'Go easy: they are doing well, say so.',
        _ => 'Push them when it helps, kindly.',
      }}\n';

  /// For a person.
  String line() => [for (final k in choices.keys) '$k ${chosen(k)}${chosen(k) == 'auto' ? ' (now ${switch (k) { 'loudness' => loudness, 'talk' => talk, _ => push }})' : ''}'].join(', ');
}
