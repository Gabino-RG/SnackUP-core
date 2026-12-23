"""Contract tests for load measurement; no external service or database is needed."""
import argparse
import asyncio
from collections import Counter, defaultdict
import json
import time

import aiohttp
from aiohttp import web
from aiohttp.test_utils import TestServer
import pytest
import socketio

from load.phase_c.pessimistic_suite import (
    MixedSockets, PessimisticRun, Response, automatic_retry_delay, attempt_once_with_retry,
    configure_file_limit, execute_all, execute_measured, gateway_samples, memory_bytes, response_evidence,
)


def test_gateway_evidence_discards_arbitrary_log_fields_and_sensitive_values():
    row = {'utc': 23.5, 'pid': 5, 'active': 10, 'lagMs': 0.1, 'queued': 1,
           'eventLoopAlive': True, 'revalidationAlive': 'private', 'private': 5,
           'counts': {'close_queue_overflow': 3, 'transport_ping_timeout': 1,
                      'private': 3, 'authorized': 'private'},
           'peaks': {'queue': 200, 'validationMs': float('nan'), 'private': 5}}
    data = gateway_samples(['private', 'snackup_ws_stats {', 'snackup_ws_stats null',
                            'INFO snackup_ws_stats ' + json.dumps(row)])
    assert len(data) == 1 and 'private' not in json.dumps(data)
    assert data[0]['eventLoopAlive'] and data[0]['active'] == 10
    assert data[0]['counts'] == {'close_queue_overflow': 3, 'transport_ping_timeout': 1}
    assert data[0]['peaks'] == {'queue': 200}


def test_real_websocket_server_disconnect_is_distinct_from_voluntary_teardown():
    async def exercise():
        server = socketio.AsyncServer(async_mode='aiohttp')
        app = web.Application()
        server.attach(app)
        tracker = MixedSockets()
        async with TestServer(app) as site, aiohttp.ClientSession() as session:
            clients = [socketio.AsyncClient(http_session=session, reconnection=False) for _ in range(2)]
            try:
                for index, client in enumerate(clients):
                    tracker.watch(client, index)
                    await client.connect(str(site.make_url('/')), transports=['websocket'])
                    tracker.subscribed(index)
                tracker.start_workload(time.monotonic())
                sid = clients[0].get_sid()
                await server.disconnect(sid)
                await asyncio.wait_for(clients[0].eio.wait(), timeout=5)
                observed = tracker.before_cleanup()
                await clients[1].disconnect()
                assert observed['peakActive'] == observed['activeAtWorkloadStart'] == 2
                assert observed['activeBeforeCleanup'] == 1
                assert observed['unexpectedDisconnects'] == tracker.cleanup_count == 1
                assert observed['disconnectReasons'] == {'server_disconnect': 1}
                assert observed['disconnects'][0]['activeAfter'] == 1
                assert observed['disconnects'][0]['sinceSubscriptionMs'] >= 0
                assert observed['disconnects'][0]['elapsedMs'] >= observed['workloadStartMs']
                assert sid not in json.dumps(observed)
            finally:
                await asyncio.gather(*(client.disconnect() for client in clients))
                await server.shutdown()

    asyncio.run(exercise())


def test_disconnects_during_setup_and_early_client_closures_cannot_be_hidden():
    tracker = MixedSockets()
    tracker.connected(0)
    tracker.disconnected(0, 'transport error')
    tracker.subscribed(0)  # late ack
    tracker.connected(1)
    tracker.start_workload(time.monotonic())
    tracker.disconnected(1, 'client disconnect')
    observed = tracker.before_cleanup()
    assert observed['disconnects'][0]['sinceSubscriptionMs'] is None
    assert observed['activeAtWorkloadStart'] == observed['peakActive'] == 1
    assert observed['activeBeforeCleanup'] == 0
    assert observed['disconnectReasons'] == {'transport_error': 1, 'client_disconnect': 1}
    assert observed['unexpectedDisconnects'] == 2


def test_disconnect_reports_bound_rows_without_dropping_counts_or_exposing_untrusted_reasons():
    tracker = MixedSockets()
    for index in range(1000):
        tracker.connected(index)
        tracker.disconnected(index, 'ping timeout /private-detail?token=private')
    tracker.disconnected(999, {'key': 'private'})
    tracker.disconnected(999, None)
    observed = tracker.before_cleanup()
    assert observed['unexpectedDisconnects'] == 1002
    assert observed['disconnectReasons'] == {'unknown': 1002}
    assert len(observed['disconnects']) == 1000 and observed['omittedDisconnectRows'] == 2
    assert 'private' not in json.dumps(observed)


def busy(delay='1'):
    return Response(503, {'error': {'code': 'SERVICE_BUSY'}}, '{}', {'retry-after': delay})


@pytest.mark.parametrize('response', [
    Response(500, {'error': {'code': 'SERVICE_BUSY'}}, '{}', {'retry-after': '1'}),
    Response(0, {}, ''), Response(503, {'error': {'code': 'OTHER'}}, '{}', {'retry-after': '1'}),
    busy('-1'), busy('6'), busy('nonsense'), busy('1.5'), busy(''),
])
def test_auto_retry_never_broadens_client_policy(response):
    assert automatic_retry_delay(response, .5) is None


@pytest.mark.parametrize('value, expected', [('0', .5), ('1', 1.5), ('5', 5.5)])
def test_retry_honors_retry_after_plus_jitter(value, expected):
    assert automatic_retry_delay(busy(value), .5) == expected


def test_retry_is_exactly_once_and_preserves_first_failure():
    calls, waits = [], []
    async def send(phase):
        calls.append(phase)
        return busy()
    async def sleep(seconds):
        waits.append(seconds)
    first, retry, final = asyncio.run(attempt_once_with_retry(send, lambda: .4, sleep))
    assert calls == ['first', 'automatic_retry']
    assert waits == [1.4]
    assert first.status == retry.status == final.status == 503


def test_successful_first_attempt_does_not_add_retry_or_sleep():
    calls = []
    async def send(phase):
        calls.append(phase)
        return Response(201, {'id': 'one'}, '{"id":"one"}')
    async def fail_sleep(seconds):
        raise AssertionError('Successful initial response must not retry')
    first, retry, final = asyncio.run(attempt_once_with_retry(send, lambda: 0, fail_sleep))
    assert calls == ['first'] and retry is None and final is first


def test_duplicate_evidence_counts_all_errors_and_compares_raw_bodies():
    result = response_evidence([
        Response(201, {'id': 'same'}, '{"id":"same"}'),
        Response(201, {'id': 'same'}, '{ "id":"same" }'),
        busy(), Response(500, {}, '{}'), Response(0, {}, ''),
    ])
    assert result == {'attempts': 5, 'status': {201: 2, 503: 1, 500: 1, 0: 1},
                      'successfulBodies': 2, 'successfulOrderIds': 1}


def test_scenario_failure_and_exception_do_not_skip_later_workloads():
    visited = []
    async def execute(name):
        visited.append(name)
        if name == 'broken':
            raise RuntimeError('private error details must not leak')
        return {'scenario': name, 'success': name != 'slow'}
    results = asyncio.run(execute_all(('slow', 'broken', '1000users'), execute))
    assert visited == ['slow', 'broken', '1000users']
    assert [row['success'] for row in results] == [False, False, True]
    assert results[1]['failureType'] == 'RuntimeError'
    assert 'private' not in json.dumps(results)


@pytest.fixture
def preflight(monkeypatch):
    from load.phase_c import verify_pessimistic_limits as limits
    # Resource/cgroup parsing itself is covered in test_pessimistic_limits.
    monkeypatch.setattr(limits, 'scenario_preflight', lambda sample, expected_workers: {'success': sample['healthy']})
    monkeypatch.setattr(limits, 'validate_history', lambda rows, expected_workers: {
        'success': all(row['healthy'] for row in rows) and rows[0]['id'] == rows[-1]['id']})


def test_dead_infrastructure_records_blocked_case_without_sending_workload(preflight):
    async def inspect():
        return {'healthy': False, 'id': 'old'}
    async def fail_if_called(name):
        raise AssertionError('Do not send a workload to dead infrastructure')
    report = asyncio.run(execute_measured('mixed', fail_if_called, inspect))
    assert report['success'] is False
    assert report['executionState'] == 'blocked_infrastructure'
    assert report['measurementValid'] is False
    assert report['elapsedSeconds'] == 0


@pytest.mark.parametrize('after', [
    {'healthy': False, 'id': 'old'},
    {'healthy': True, 'id': 'replacement'},
])
def test_oom_or_replacement_during_measurement_cannot_pass(preflight, after):
    snapshots = iter([{'healthy': True, 'id': 'old'}, after])
    async def inspect():
        return next(snapshots)
    async def execute(name):
        return {'scenario': name, 'success': True, 'metrics': {'reads': {'p95Ms': 10}}, 'failures': {}}
    report = asyncio.run(execute_measured('reads', execute, inspect))
    assert report['executionState'] == 'executed'
    assert report['measurementValid'] is False and report['success'] is False
    assert report['metrics']['reads']['p95Ms'] == 10  # Retain evidence; do not call it valid capacity.


def test_slow_measurement_keeps_its_failure_even_with_healthy_infrastructure(preflight):
    async def inspect():
        return {'healthy': True, 'id': 'old'}
    async def execute(name):
        return {'scenario': name, 'success': False, 'metrics': {'reads': {'p95Ms': 900}},
                'failures': {'Read p95 >=750ms': 1}}
    report = asyncio.run(execute_measured('reads', execute, inspect))
    assert report['executionState'] == 'executed'
    assert report['measurementValid'] is True
    assert report['success'] is False and report['failures'] == {'Read p95 >=750ms': 1}


def test_missing_measurements_do_not_pass_even_if_infrastructure_stays_healthy(preflight):
    async def inspect():
        return {'healthy': True, 'id': 'old'}
    async def execute(name):
        return {'scenario': name, 'success': True, 'metrics': {}, 'failures': {}}
    report = asyncio.run(execute_measured('reads', execute, inspect))
    assert report['measurementValid'] is False and report['success'] is False


def bare_run(scenario='reads', memory='2GiB / 2GiB'):
    run = object.__new__(PessimisticRun)
    run.expected_workers = 1
    run.args = argparse.Namespace(scenario=scenario)
    run.failures, run.details = [], {}
    run.worker_samples = [
        {'time': 0, 'workers': [{'pid': 1, 'cpuSeconds': 0, 'rssBytes': 200 * 2**20}]},
        {'time': 10, 'workers': [{'pid': 1, 'cpuSeconds': 2, 'rssBytes': 200 * 2**20}]},
    ]
    run.monitor = [{'elapsed': 5, 'containers': [{'MemUsage': memory, 'CPUPerc': '100.0%'}]}]
    return run


def test_combined_memory_budget_is_2048_not_inherited_3584():
    run = bare_run(memory='2049MiB / 4GiB')
    report = run.resource_summary()
    assert report['budgetMiB'] == 2048
    assert 'Combined service memory exceeds 2048 MiB' in run.failures


def test_one_worker_does_not_require_multiworker_cpu_balance():
    run = bare_run()
    result = run.resource_summary()
    assert result['peakContainersMiB'] == 2048
    assert not run.failures
    assert result['workerBalanceCriterion'] == 'not applicable: one worker'


def test_selected_two_workers_require_two_stable_observed_processes():
    run = bare_run()
    run.expected_workers = 2
    for row in run.worker_samples:
        row['workers'].append({**row['workers'][0], 'pid': 2})
    result = run.resource_summary()
    assert result['expectedApiWorkers'] == 2 and len(result['workers']) == 2
    assert not run.failures
    assert result['workerBalanceCriterion'] == 'observed only: this profile has no CPU balance SLO'


@pytest.mark.parametrize('selected,observed', [(1, 2), (2, 1), (2, 4)])
def test_observed_worker_count_cannot_override_selected_profile(selected, observed):
    run = bare_run()
    run.expected_workers = selected
    for row in run.worker_samples:
        row['workers'] = [{**row['workers'][0], 'pid': pid} for pid in range(1, observed + 1)]
    run.resource_summary()
    assert 'API worker count differs from selected profile' in run.failures


def test_two_worker_restart_does_not_pass_even_when_each_sample_has_two_processes():
    run = bare_run()
    run.expected_workers = 2
    for row in run.worker_samples:
        row['workers'].append({**row['workers'][0], 'pid': 2})
    run.worker_samples[-1]['workers'][-1]['pid'] = 3
    run.resource_summary()
    assert 'API worker restarted or monitoring differs from selected profile' in run.failures


def test_measurement_passes_explicit_worker_selection_to_every_preflight(monkeypatch):
    from load.phase_c import verify_pessimistic_limits as limits
    calls = []
    def preflight(sample, expected_workers):
        calls.append(('preflight', expected_workers))
        return {'success': expected_workers == 2}
    def validate(samples, expected_workers):
        calls.append(('history', expected_workers))
        return {'success': expected_workers == 2}
    monkeypatch.setattr(limits, 'scenario_preflight', preflight)
    monkeypatch.setattr(limits, 'validate_history', validate)
    async def inspect():
        return {}
    async def execute(name):
        return {'metrics': {'read': {'count': 1}}, 'success': True}
    report = asyncio.run(execute_measured('reads', execute, inspect, expected_workers=2))
    assert report['measurementValid'] is True and report['success'] is True
    assert calls == [('preflight', 2), ('preflight', 2), ('history', 2)]


def test_read_cpu_uses_only_steady_window_and_two_shared_cpus():
    run = bare_run()
    run.details['readingStages'] = [{'users': 1000, 'start': 15, 'end': 105}]
    run.monitor = [{'elapsed': 2, 'containers': [{'MemUsage': '1GiB', 'CPUPerc': '200%'}]},
                   {'elapsed': 50, 'containers': [{'MemUsage': '1GiB', 'CPUPerc': '120%'}]}]
    report = run.resource_summary()
    assert report['readingStages'][0]['meanTwoCpuUtilizationPercent'] == 60
    assert not run.failures


def test_busy_read_cpu_marks_capacity_failure_without_hiding_metrics():
    run = bare_run()
    run.details['readingStages'] = [{'users': 1000, 'start': 0, 'end': 10}]
    run.details['stages'] = [{'name': 'reads_1000', 'success': True}]
    run.monitor[0]['containers'][0]['CPUPerc'] = '160%'
    assert run.resource_summary()['readingStages'][0]['meanTwoCpuUtilizationPercent'] == 80
    assert run.failures
    assert run.details['stages'][0]['success'] is False


def test_login_worker_rss_is_checked_in_named_suite_scenario():
    run = bare_run('logins')
    run.worker_samples[1]['workers'][0]['rssBytes'] = 400 * 2**20
    run.resource_summary()
    assert 'Login worker RSS >=400 MiB' in run.failures


def test_stage_exception_keeps_following_stage_executable():
    run = bare_run()
    async def bad():
        raise TimeoutError()
    async def good():
        run.details['laterRan'] = True
    async def stages():
        await run.stage('50', bad)
        await run.stage('1000', good)
    asyncio.run(stages())
    assert run.details['laterRan']
    assert [row['success'] for row in run.details['stages']] == [False, True]


def test_memory_units_and_limits_are_not_confused():
    assert memory_bytes('768MiB / 1GiB') == 768 * 2**20
    assert memory_bytes('1.5GiB / 2GiB') == 1.5 * 2**30
    with pytest.raises(ValueError):
        memory_bytes('unknown')


@pytest.mark.parametrize('hard,target', [(4096, 4096), (16384, 8192), (-1, 8192)])
def test_file_limit_preserves_infinity_and_has_a_recorded_capacity(hard, target):
    class Resource:
        RLIMIT_NOFILE = 7
        RLIM_INFINITY = -1
        @staticmethod
        def getrlimit(which):
            return 1024, hard
        @staticmethod
        def setrlimit(which, values):
            assert which == 7 and values == (target, hard)
    assert configure_file_limit(Resource) == {'soft': target, 'hard': hard, 'minimumRequired': 4096}


def test_too_small_generator_is_rejected_before_load():
    class Resource:
        RLIMIT_NOFILE = 7
        RLIM_INFINITY = -1
        @staticmethod
        def getrlimit(which):
            return 1024, 2048
    with pytest.raises(ValueError, match='4096'):
        configure_file_limit(Resource)
