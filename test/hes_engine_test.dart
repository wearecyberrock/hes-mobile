import 'package:flutter_test/flutter_test.dart';
import 'package:hes_mobile/hes/hes_engine.dart';

HesData _sampleData() {
  final branches = [
    {
      'id': 'flesh',
      'name': 'Flesh',
      'stats': [
        {'id': 'flesh.strength', 'name': 'Strength', 'short': 'STR'},
        {'id': 'flesh.stamina', 'name': 'Stamina', 'short': 'STA'},
      ],
    },
    {
      'id': 'mind',
      'name': 'Mind',
      'stats': [
        {'id': 'mind.focus', 'name': 'Focus', 'short': 'FOC'},
      ],
    },
  ];
  final statIndex = <String, Map<String, dynamic>>{
    'flesh.strength': {'id': 'flesh.strength', 'name': 'Strength', 'short': 'STR', 'branch': 'flesh'},
    'flesh.stamina': {'id': 'flesh.stamina', 'name': 'Stamina', 'short': 'STA', 'branch': 'flesh'},
    'mind.focus': {'id': 'mind.focus', 'name': 'Focus', 'short': 'FOC', 'branch': 'mind'},
  };
  final classes = {
    'fallback': 'Wanderer',
    'classes': [
      {
        'name': 'Vanguard',
        'match': ['flesh.strength', 'flesh.stamina'],
      },
    ],
  };
  final modules = {
    'pushups': {
      'id': 'pushups',
      'name': 'Push-ups',
      'kind': 'count',
      'unit': 'reps',
      'xp': 10,
      'feeds': [
        {'stat': 'flesh.strength', 'gain': 0.2, 'per': 20},
      ],
    },
    'abstain': {
      'id': 'abstain',
      'name': 'Abstain',
      'kind': 'abstain_streak',
      'xp': 5,
      'feeds': [
        {'stat': 'mind.focus', 'gain': 0.3},
      ],
      'relapse': [
        {'stat': 'mind.focus', 'gain': -0.5},
      ],
    },
  };
  return HesData(statIndex, branches, classes, const [], modules);
}

void main() {
  test('rank ladder covers E through Monarch', () {
    expect(rank(0), 'E');
    expect(rank(12), 'D');
    expect(rank(30), 'C');
    expect(rank(50), 'B');
    expect(rank(65), 'A');
    expect(rank(80), 'S');
    expect(rank(90), 'SS');
    expect(rank(99), 'SSS');
    expect(rank(110), 'EX');
    expect(rank(125), 'National');
    expect(rank(140), 'Monarch');
  });

  test('dayOf shifts boundary to 04:00 local time', () {
    final beforeFour = DateTime(2026, 11, 30, 3, 59);
    final atFour = DateTime(2026, 11, 30, 4, 0);
    expect(dayOf(beforeFour), DateTime(2026, 11, 29));
    expect(dayOf(atFour), DateTime(2026, 11, 30));
  });

  test('replay deterministically applies logs, caps, and ignores undone events', () {
    final data = _sampleData();
    final start = DateTime(2026, 11, 1, 8, 0);
    final baseline = {
      'start': start.millisecondsSinceEpoch ~/ 1000,
      'assessed': ['flesh.strength', 'flesh.stamina', 'mind.focus'],
      'stats': {'flesh.strength': 10.0, 'flesh.stamina': 10.0, 'mind.focus': 10.0},
    };
    final events = [
      {
        'id': 'ev-1',
        'at': start.add(const Duration(hours: 1)).millisecondsSinceEpoch / 1000,
        'status': 'applied',
        'source': 'you',
        'kind': 'log',
        'module': 'pushups',
        'quantity': 40,
      },
      {
        'id': 'ev-2',
        'at': start.add(const Duration(hours: 2)).millisecondsSinceEpoch / 1000,
        'status': 'undone',
        'source': 'you',
        'kind': 'log',
        'module': 'pushups',
        'quantity': 100,
      },
    ];
    final state = replay(data, baseline, events, const {}, until: start.add(const Duration(hours: 3)));
    expect(state.stats['flesh.strength']!, greaterThan(10.0));
    expect(state.xpTotal, 10);
    expect(state.className, 'Vanguard');
  });

  test('abstain streak resets on relapse', () {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day, 12);
    final yesterday = today.subtract(const Duration(days: 1));
    final events = [
      {'status': 'applied', 'module': 'abstain', 'at': yesterday.millisecondsSinceEpoch / 1000, 'quantity': 1},
      {'status': 'applied', 'module': 'abstain', 'at': today.millisecondsSinceEpoch / 1000, 'quantity': 0},
    ];
    final (cur, best) = streak(events, 'abstain', kind: 'abstain_streak');
    expect(cur, 0);
    expect(best, 1);
  });
}
