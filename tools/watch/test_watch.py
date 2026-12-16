"""Tests for watch.py: python3 -m unittest discover -s tools/watch (no network: http is replaced)."""
import json
import os
import unittest
from unittest import mock

import watch

REPO = {'full_name': 'o/r'}


def run(conclusion, branch='main', repo='o/r', no=7, attempt=1):
    return {'workflow_run': {'id': no, 'run_number': no, 'run_attempt': attempt, 'workflow_id': 1, 'name': 'iOS TestFlight',
                             'conclusion': conclusion, 'head_branch': branch, 'html_url': 'u',
                             'head_repository': {'full_name': repo}}, 'repository': REPO}


class Base(unittest.TestCase):
    def setUp(self):
        watch.problems.clear()
        self.sent, self.detail = [], {}
        p = mock.patch.object(watch, 'send', side_effect=lambda k, s, t, status='open', **d: (self.sent.append(
            (k, s, status)), self.detail.__setitem__(k, d)))
        p.start()
        self.addCleanup(p.stop)


class WorkflowRun(Base):
    def gh(self, prev, attempt_prev='success', prev_repo='o/r'):
        def gh(path):
            self.paths.append(path)
            if path.startswith('actions/runs/7/attempts/'):
                return {'conclusion': attempt_prev}
            return {'workflow_runs': [{'id': 7, 'run_number': 7, 'conclusion': 'success', 'head_repository': {'full_name': 'o/r'}},
                                      {'id': 9, 'run_number': 6, 'conclusion': 'failure', 'head_repository': {'full_name': 'x/r'}},
                                      {'id': 6, 'run_number': 5, 'conclusion': prev, 'head_repository': {'full_name': prev_repo}}]}
        self.paths = []
        return gh

    def test_rerun_that_passes_resolves_from_its_failed_attempt(self):
        watch.workflow_run(run('success', attempt=2), self.gh('success', attempt_prev='failure'))
        self.assertEqual(self.sent, [('gh:ios-testflight', 'info', 'resolved')])
        self.assertEqual(self.paths, ['actions/runs/7/attempts/1'])

    def test_rerun_after_a_passing_attempt_sends_nothing(self):
        watch.workflow_run(run('success', attempt=3), self.gh('failure', attempt_prev='success'))
        self.assertEqual(self.sent, [])

    def test_a_forks_failed_main_run_is_not_the_previous_run(self):
        watch.workflow_run(run('success'), self.gh('success'))   # the fork's failure (id 9) sits between
        self.assertEqual(self.sent, [])

    def test_failure_raises(self):
        watch.workflow_run(run('failure'))
        self.assertEqual(self.sent, [('gh:ios-testflight', 'high', 'open')])

    def test_success_after_failure_resolves(self):
        watch.workflow_run(run('success'), self.gh('failure'))
        self.assertEqual(self.sent, [('gh:ios-testflight', 'info', 'resolved')])

    def test_success_after_success_sends_nothing(self):
        watch.workflow_run(run('success'), self.gh('success'))
        self.assertEqual(self.sent, [])

    def test_fork_main_and_other_branches_ignored(self):
        watch.workflow_run(run('failure', repo='x/r'))
        watch.workflow_run(run('failure', branch='feat/x'))
        watch.workflow_run(run('cancelled'))
        self.assertEqual(self.sent, [])


class Deployment(Base):
    def ev(self, state, env='Production', login='vercel[bot]'):
        return {'deployment': {'environment': env, 'creator': {'login': login}},
                'deployment_status': {'state': state, 'target_url': 't'}}

    def test_vercel_production_only(self):
        watch.deployment(self.ev('failure'))
        watch.deployment(self.ev('success'))
        watch.deployment(self.ev('failure', env='Preview'))
        watch.deployment(self.ev('failure', env='release', login='github-actions[bot]'))
        self.assertEqual(self.sent, [('deploy:vercel', 'high', 'open'), ('deploy:vercel', 'info', 'resolved')])


class Probe(Base):
    def test_down_raises_and_heartbeat_always(self):
        codes = {watch.SITE: 0, watch.AI: 503}
        with mock.patch.object(watch, 'http', side_effect=lambda u, *a, **k: (codes.get(u, 200), 5, b'')), \
                mock.patch.dict(os.environ, {'SUPABASE_URL': '', 'SUPABASE_ANON_KEY': ''}):
            watch.probe(wait=0)
        self.assertEqual(self.sent, [('down:site', 'urgent', 'open'), ('heartbeat:github', 'info', 'ok')])
        checks = self.detail['heartbeat:github']['checks']
        self.assertEqual({k: v['ok'] for k, v in checks.items()}, {'down:site': False, 'down:ai': True})


class Expiry(Base):
    def test_rdap_and_levels(self):
        now = 1_800_000_000
        data = {'events': [{'eventAction': 'registration', 'eventDate': '2020-01-01T00:00:00Z'},
                           {'eventAction': 'expiration', 'eventDate': '2027-01-25T08:00:00.000Z'}]}
        self.assertEqual(watch.rdap_days(data, now), 10)
        self.assertIsNone(watch.rdap_days({}, now))
        ok = [watch.expiry(k, 'x', d, 30, 7)['ok'] for k, d in (('a', 40), ('b', 20), ('c', 3), ('d', None))]
        self.assertEqual(ok, [True, False, False, False])   # the heartbeat clears an expiry alert only at 30+
        self.assertEqual(self.sent, [('b', 'high', 'open'), ('c', 'urgent', 'open'), ('d', 'urgent', 'open')])


class Send(unittest.TestCase):
    def setUp(self):
        watch.problems.clear()

    def test_without_key_sends_nothing_and_stays_green(self):
        with mock.patch.object(watch, 'http') as h, mock.patch.dict(os.environ, {'OPS_ALERT_KEY': ''}):
            watch.send('down:ai', 'high', 't')
        h.assert_not_called()
        self.assertEqual(watch.problems, [])

    def test_body_and_failed_send(self):
        env = {'OPS_ALERT_KEY': 'k', 'SUPABASE_URL': 'https://p.supabase.co/', 'RUN_URL': 'r'}
        with mock.patch.object(watch, 'http', return_value=(500, 1, b'')) as h, mock.patch.dict(os.environ, env):
            watch.send('x' * 50, 'urgent', 'title', code=0)
        url, headers = h.call_args.args
        self.assertEqual(url, 'https://p.supabase.co/functions/v1/ops-alert?source=watch')
        self.assertEqual(headers['x-ops-key'], 'k')
        body = json.loads(h.call_args.kwargs['data'])
        self.assertEqual(body, {'kind': 'x' * 40, 'detail': {'severity': 'urgent', 'status': 'open', 'title': 'title',
                                                             'run': 'r', 'code': 0}})
        self.assertEqual(watch.problems, ['x' * 40, 'send:' + 'x' * 40])


if __name__ == '__main__':
    unittest.main()
