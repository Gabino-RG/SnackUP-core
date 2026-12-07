"""Reject resource reports that silently exceed the promised isolated budget."""
from copy import deepcopy
import pytest
from load.phase_c import verify_pessimistic_limits as limits


@pytest.fixture(autouse=True)
def host(monkeypatch):
    monkeypatch.setattr(limits, 'host_metadata', lambda: {'testOnly': True})


def sample():
    return {'utc': 'test', 'monotonicSeconds': 1, 'generatorAffinity': [2, 3], 'errors': [], 'services': {
        name: {'id': name, 'state': 'running', 'health': 'healthy', 'configuredMemoryBytes': budget, 'configuredMemorySwapBytes': budget,
               'configuredCpuSet': '0-1', 'oomKilled': False, 'restarts': 0,
               'runtimeSettings': dict({'app': limits.RUNTIME, 'tls': limits.TLS_RUNTIME}.get(name, {})),
               'cgroup': {'memoryMax': str(budget), 'memorySwapMax': '0', 'memoryCurrentBytes': 1,
                          'memoryPeakBytes': 1, 'cpuSetEffective': '0-1', 'memoryEvents': {'oom': 0, 'oom_kill': 0}}}
        for name, budget in limits.BUDGET.items()}}


def test_exact_combined_budget_and_separate_generator_are_accepted():
    report = limits.validate_history([sample(), sample()])
    assert report['success'] is True
    assert report['expectedApiWorkers'] == 1
    assert report['configuredTotalBytes'] == 2147483648
    assert report['configuredBudgetBytesByService'] == {'app': 1152 * 2**20, 'db': 512 * 2**20, 'tls': 384 * 2**20}


@pytest.mark.parametrize('alter', [
    lambda row: row['services']['app'].update(configuredMemoryBytes=3 * 2**30),
    lambda row: row['services']['db']['cgroup'].update(memoryMax='max'),
    lambda row: row['services']['tls']['cgroup'].update(memorySwapMax='134217728'),
    lambda row: row['services']['app'].update(configuredCpuSet='0-3'),
    lambda row: row['services']['app']['cgroup'].update(cpuSetEffective='2-3'),
    lambda row: row.update(generatorAffinity=[0, 1, 2, 3]),
    lambda row: row['services']['app']['cgroup']['memoryEvents'].update(oom_kill=1),
    lambda row: row['services']['app'].update(restarts=1),
    lambda row: row['services'].pop('tls'),
    lambda row: row['errors'].append('PermissionError'),
    lambda row: row['services']['app']['runtimeSettings'].update(SNACKUP_WORKERS='4'),
    lambda row: row['services']['tls']['runtimeSettings'].update(GOMEMLIMIT='1GiB'),
    lambda row: row['services']['tls']['runtimeSettings'].pop('GOMAXPROCS'),
])
def test_misconfigured_or_failed_runtime_is_not_reported_as_passed(alter):
    row = sample()
    alter(row)
    assert limits.validate_history([row])['success'] is False


def test_recreated_container_cannot_reset_oom_history_silently():
    before = sample()
    after = deepcopy(before)
    after['services']['app']['id'] = 'replacement'
    assert limits.validate_history([before, after])['checks']['containerIdentityStable'] is False


def test_missing_measurements_do_not_pass():
    assert limits.validate_history([])['success'] is False


def test_scenario_preflight_distinguishes_healthy_services_from_failed_health_checks():
    row = sample()
    assert limits.scenario_preflight(row)['success'] is True
    row['services']['tls']['health'] = 'unhealthy'
    assert limits.scenario_preflight(row)['checks']['allServicesHealthy'] is False
    assert limits.scenario_preflight(row)['success'] is False


def test_scenario_preflight_preserves_oom_evidence_without_returning_private_configuration():
    row = sample()
    row['services']['tls'].update(state='exited', oomKilled=True)
    row['services']['tls']['credentials'] = 'must not leak'
    result = limits.scenario_preflight(row)
    assert result['success'] is False
    assert result['services']['tls']['oomKilled'] is True
    assert 'credentials' not in result['services']['tls']


def test_baseline_is_one_worker_and_two_requires_explicit_selection(monkeypatch):
    monkeypatch.delenv('WORKERS', raising=False)
    assert limits.selected_workers() == 1
    assert limits.expected_runtime() == limits.RUNTIME
    monkeypatch.setenv('WORKERS', '2')
    assert limits.selected_workers() == 2
    assert limits.expected_runtime(2) == {**limits.RUNTIME, 'SNACKUP_WORKERS': '2'}
    row = sample()
    row['services']['app']['runtimeSettings']['SNACKUP_WORKERS'] = '2'
    # Neither an observed container nor an ambient environment value can
    # silently change the validator's default expectation of one worker.
    assert limits.validate_history([row])['success'] is False
    assert limits.scenario_preflight(row)['success'] is False
    report = limits.validate_history([row], expected_workers=2)
    assert report['success'] is True and report['expectedApiWorkers'] == 2
    preflight = limits.scenario_preflight(row, expected_workers=2)
    assert preflight['success'] is True and preflight['expectedApiWorkers'] == 2


@pytest.mark.parametrize('value', [0, 3, 4, True, None, 1.0, '4', '02', '2 ', '', 'auto'])
def test_other_worker_expectations_are_rejected_before_measurement(value):
    with pytest.raises(ValueError, match='only 1 or 2'):
        limits.expected_runtime(value)
    with pytest.raises(ValueError, match='only 1 or 2'):
        limits.validate_history([sample()], expected_workers=value)


def test_unsupported_environment_selection_is_rejected(monkeypatch):
    monkeypatch.setenv('WORKERS', '4')
    with pytest.raises(ValueError, match='only 1 or 2'):
        limits.selected_workers()


@pytest.mark.parametrize('changed', ['1', '4'])
def test_selected_two_worker_profile_rejects_runtime_drift(changed):
    before = sample()
    before['services']['app']['runtimeSettings']['SNACKUP_WORKERS'] = '2'
    after = deepcopy(before)
    after['services']['app']['runtimeSettings']['SNACKUP_WORKERS'] = changed
    report = limits.validate_history([before, after], expected_workers=2)
    assert report['success'] is False
    assert report['checks']['selectedWorkerRuntimeSettings'] is False


@pytest.mark.parametrize('key,value', [
    ('SNACKUP_POOL_SIZE', '20'), ('SNACKUP_MAX_OVERFLOW', '10'),
    ('SNACKUP_PASSWORD_CONCURRENCY', '4'), ('SNACKUP_WRITE_CONCURRENCY', '2'),
])
def test_two_worker_experiment_does_not_allow_per_worker_limits_to_drift(key, value):
    row = sample()
    row['services']['app']['runtimeSettings'].update(SNACKUP_WORKERS='2', **{key: value})
    assert limits.validate_history([row], expected_workers=2)['success'] is False
