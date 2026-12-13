import 'dart:math';
// Morning brief, stats, money in, cost watcher, sales sidekick and phone-to-laptop jobs.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hes/hes/brain/actions.dart';
import 'package:hes/hes/tools/business_brief.dart';
import 'package:hes/hes/tools/cost_watch.dart';
import 'package:hes/hes/tools/laptop_jobs.dart';
import 'package:hes/hes/tools/sales.dart';

void main() {
  group('laptop jobs', () {
    test('a job goes on the Delegation Board and pings once when it is done', () async {
      final ext = <String, dynamic>{};
      String? sentAgent;
      LaptopJobs.add = (title, agent) async {
        sentAgent = agent;
        return {'id': 'bt_1', 'status': 'todo', 'agent': agent};
      };
      var status = 'running';
      LaptopJobs.board = () async => [
            {'id': 'bt_1', 'status': status, 'summary': 'Rendered intro.mp4 to Carmic/out'}
          ];
      final r = await LaptopJobs(ext).start('fix the site build with Claude Code', agent: LaptopJobs.agentFor('use claude code'));
      expect(r, contains("laptop's Claude Code"));
      expect(sentAgent, 'claude');
      expect(await LaptopJobs(ext).poll(), isEmpty, reason: 'still running');
      status = 'done';
      final done = await LaptopJobs(ext).poll();
      expect(done.single, contains('Laptop job done'));
      expect(done.single, contains('Rendered intro.mp4'));
      expect(await LaptopJobs(ext).poll(), isEmpty, reason: 'pinged once');
    });

    test('laptop off: says so, keeps nothing', () async {
      final ext = <String, dynamic>{};
      LaptopJobs.add = (t, a) async => throw Exception('Failed host lookup');
      expect(await LaptopJobs(ext).start('render'), contains('did not take it'));
      expect(LaptopJobs(ext).jobs, isEmpty);
    });

    test('board columns flatten into cards', () {
      final cards = LaptopJobs.cardsFrom(jsonEncode({
        'columns': {
          'todo': [{'id': 'a'}],
          'done': [{'id': 'b'}]
        }
      }));
      expect(cards.map((c) => c['id']), ['a', 'b']);
      expect(LaptopJobs.agentFor('ask antigravity'), 'antigravity');
      expect(LaptopJobs.agentFor('render this'), 'auto');
    });
  });

  group('stats and money', () {
    final now = DateTime(2026, 12, 13, 8);

    test("yesterday's gains are the difference of two days", () {
      final ext = <String, dynamic>{};
      SocialStats(ext)
        ..record('tiktok', followers: 1000, views: 20000, on: DateTime(2026, 12, 11))
        ..record('tiktok', followers: 1042, views: 20450, on: DateTime(2026, 12, 12));
      final y = SocialStats(ext).yesterday('tiktok', now: now)!;
      expect((y.followers, y.newFollowers, y.newViews), (1042, 42, 450));
      expect(SocialStats(ext).yesterday('youtube', now: now), isNull);
    });

    test('the Stats tab imports; phone reads parse K and M', () {
      final ext = <String, dynamic>{};
      expect(
          SocialStats(ext).importRows([
            ['date', 'platform', 'followers', 'views'],
            ['2026-12-12', 'YouTube', '1,204', '35,010'],
            ['bad', 'tiktok', '1', '2'],
          ]),
          1);
      expect(SocialStats.parseReport('All done. followers=1234 views=56789'), (followers: 1234, views: 56789));
      expect(SocialStats.parseReport('You have 12.5K followers and 1.2M likes').followers, 12500);
      expect(SocialStats.parseReport('1,204 subscribers · 35,010 views').views, 35010);
    });

    test('money in counts credits only', () {
      final at = now.millisecondsSinceEpoch;
      final m = MoneyIn.fromNotifications([
        {'at': at, 'app': 'NCB', 'title': 'Credit alert', 'text': 'JMD 15,000.00 credited to your account'},
        {'at': at, 'app': 'Lynk', 'text': 'Kemar sent you J\$2,500'},
        {'at': at, 'app': 'NCB', 'text': 'JMD 3,000 debited for purchase'},
        {'at': at, 'app': 'PayPal', 'text': 'You received a payment of \$40.00 USD'},
        {'at': at - 3 * 86400000, 'app': 'NCB', 'text': 'JMD 99 credited'},
      ], at - 86400000);
      expect(m.totals, {'JMD': 17500.0, 'USD': 40.0});
    });

    test('the brief card shows the goal per platform', () {
      final c = MorningBrief.card(
        stats: {'youtube': (followers: 1204, newFollowers: 12, newViews: 450), 'tiktok': (followers: 800, newFollowers: 3, newViews: 120), 'instagram': null},
        messages: {'WhatsApp': 7},
        money: {'JMD': 17500},
        tasks: ['Edit the long-form', 'Send 3 teardown DMs', 'Gym', 'extra'],
      );
      final h = '${c['html']}';
      expect(c['template'], 'object');
      expect(h, contains('GOAL OVER 300'));
      expect('✓'.allMatches(h).length, 1);
      expect('✗'.allMatches(h).length, 1);
      expect(h, contains('no data'));
      expect(h, contains('JMD 17500'));
      expect(h, isNot(contains('extra')), reason: '3 tasks');
    });
  });

  group('cost watcher', () {
    final now = DateTime(2026, 12, 13, 9);

    test('a failed Hostinger renewal is a warning at once, once', () {
      final b = CostWatch.read(
          from: 'Hostinger <billing@hostinger.com>',
          subject: 'Payment failed for your hosting renewal',
          body: 'We were unable to charge your card for Premium Web Hosting (US\$35.88). Update your payment method by Dec 20.',
          source: 'Gmail',
          now: now)!;
      expect((b.service, b.status, b.amount), ('Hostinger', 'failed', 'US\$35.88'));
      expect(b.due, DateTime(2026, 12, 20));
      final ext = <String, dynamic>{};
      final w = CostWatch(ext).warnings([b], now: now);
      expect(w.single, contains('FAILED'));
      expect(CostWatch(ext).warnings([b], now: now), isEmpty);
    });

    test('a renewal in 3 days warns once a day; a renewed one does not', () {
      final due = CostWatch.read(from: 'Canva', subject: 'Your Canva Pro subscription renews in 3 days', body: 'You will be charged \$14.99', source: 'Gmail', now: now)!;
      expect(due.status, 'due');
      final ext = <String, dynamic>{};
      expect(CostWatch(ext).warnings([due], now: now).single, contains('in 3 days'));
      expect(CostWatch(ext).warnings([due], now: now), isEmpty);
      expect(CostWatch(ext).warnings([due], now: now.add(const Duration(days: 1))).single, contains('in 2 days'));
      final paid = CostWatch.read(from: 'Canva', subject: 'Your Canva subscription has been renewed', body: 'Receipt', source: 'Gmail', now: now)!;
      expect(CostWatch(<String, dynamic>{}).warnings([due, paid], now: now), isEmpty);
    });

    test('not about billing: ignored; dates in many shapes', () {
      expect(CostWatch.read(from: 'Mom', subject: 'Dinner', body: 'Come by at 6', source: 'WhatsApp'), isNull);
      expect(CostWatch.dueDate('renews on 20/12/2026', now), DateTime(2026, 12, 20));
      expect(CostWatch.dueDate('expires January 5', now), DateTime(2027, 1, 5));
      expect(CostWatch.dueDate('due tomorrow', now), DateTime(2026, 12, 14));
    });

    test('emails come out of any Composio shape', () {
      final e = CostWatch.emailsFrom({
        'data': {
          'messages': [
            {'sender': 'Hostinger', 'subject': 'Invoice', 'messageText': 'Pay by Dec 20'},
            {'payload': '{"subject":"Renewal","snippet":"renews soon","from":"Canva"}'},
          ]
        }
      });
      expect(e.map((x) => x.subject), ['Invoice', 'Renewal']);
    });
  });

  group('sales sidekick', () {
    test('two drafts in the same millisecond never share an id or an approval code', () {
      final ext = <String, dynamic>{};
      final s = Sales(ext, random: _SameEveryTime())..approvers = ['Melburn'];
      final a = s.addDraft('@kemar', 'tiktok', 'Yo Kemar', now: 1765600000000);
      final b = s.addDraft('@shan', 'instagram', 'Hi Shan', now: 1765600000000);
      expect(a['id'], isNot(b['id']));
      expect(a['code'], isNot(b['code']));
      expect(s.leads.length, 2);
      expect(s.approverReply('Melburn', 'YES ${a['code']}'), contains('Melburn said yes'));
      expect(s.find('@shan')!['status'], 'draft');
    });

    test('draft → approve → sent → reply, and an approver code approves only that draft', () {
      final ext = <String, dynamic>{};
      final s = Sales(ext)..approvers = ['Melburn'];
      final a = s.addDraft('@kemar', 'tiktok', 'Yo Kemar, free teardown?');
      final b = s.addDraft('@shan', 'instagram', 'Hi Shan');
      expect(s.approverReply('Random', 'YES ${a['code']}'), isNull, reason: 'only approvers');
      expect(s.approverReply('Melburn', 'yes 0000'), isNull, reason: 'wrong code');
      expect(s.approverReply('Melburn', 'YES ${a['code']}'), contains('Melburn said yes'));
      expect(s.find('@kemar')!['status'], 'approved');
      expect(s.find('@shan')!['status'], 'draft');
      expect(b['status'], 'draft');
      s.markSent(s.find('@kemar')!);
      expect(s.prospectReply('Instagram', 'kemar', 'sure!'), isNull, reason: 'wrong platform');
      expect(s.prospectReply('TikTok', 'Kemar', 'Sure, send it!'), contains('replied'));
      expect(s.find('kemar')!['status'], 'replied');
      expect('${s.card()['html']}', contains('replied <b>1</b>'));
    });

    test('approve twice says so; no draft says so', () {
      final s = Sales(<String, dynamic>{});
      expect(s.approve('@nobody'), contains('No draft'));
      s.addDraft('@x', 'instagram', 'hi');
      s.approve('@x');
      expect(s.approve('@x'), contains('already approved'));
    });
  });

  test('content report: counts, links and yesterday', () {
    final c = ContentReport.card([
      (file: 'ep12.mp4', platforms: 'youtube, tiktok', status: 'posted (laptop) 2026-12-12', links: 'https://youtu.be/abc https://www.tiktok.com/@a/video/1', when: null),
      (file: 'short3.mp4', platforms: 'instagram', status: 'failed: web', links: '', when: null),
      (file: 'short4.mp4', platforms: 'tiktok', status: 'ready', links: '', when: null),
    ], {'youtube': (followers: 10, newFollowers: 1, newViews: 320), 'tiktok': null, 'instagram': null});
    final h = '${c['html']}';
    expect(h, contains('Posted <b>1</b> · waiting <b>1</b> · failed <b>1</b>'));
    expect(h, contains('youtu.be'));
    expect(h, contains('Youtube 320 views'));
  });

  group('instant commands', () {
    BrainAction one(String s) => InstantParser.parse(s)!.actions.single;

    test('brief, stats, bills', () {
      expect(one('morning brief').type, 'brief');
      expect(one('update my stats on tiktok').args['platform'], 'tiktok');
      expect(one('check my bills').type, 'costs');
      expect(one('how did my posts do?').args['do'], 'check');
    });

    test('laptop jobs keep the original words', () {
      final a = one("use my laptop's Claude Code to fix the Carmic build");
      expect((a.type, a.args['agent'], a.args['task']), ('laptop', 'claude', 'fix the Carmic build'));
      expect(one('render the Intro Short in Carmic').args['task'], 'Render the Intro Short in Carmic');
      expect(one('on my laptop, export the brand kit').args['agent'], 'auto');
    });

    test('sales DMs', () {
      final d = one('draft a teardown dm to @kemar.cooks on tiktok, he posts cooking shorts');
      expect((d.args['do'], d.args['handle'], d.args['platform'], d.args['note']), ('draft', '@kemar.cooks', 'tiktok', 'he posts cooking shorts'));
      expect(one('approve the dm to @kemar.cooks').args['do'], 'approve');
      expect(one('send the DM to kemar.cooks').args['do'], 'send');
      expect(one('show my pipeline').args['do'], 'list');
      final ap = one('set sales approvers Melburn and Shakir');
      expect((ap.args['do'], ap.args['names']), ('approvers', 'Melburn, Shakir'));
      expect(one('set dm approvers to nobody').args['names'], '');
    });
  });
}

/// A Random that always answers the same: forces the id and code collisions the sales sidekick must survive.
class _SameEveryTime implements Random {
  @override
  int nextInt(int max) => 7 % max;
  @override
  double nextDouble() => 0.5;
  @override
  bool nextBool() => true;
}
