"""Reject ambiguous deployment origins before requests or cookies are handled."""
import pytest
from pydantic import ValidationError

from snackup.config import Settings


@pytest.mark.parametrize('field', ['public_origin', 'kitchen_public_origin', 'administration_public_origin'])
@pytest.mark.parametrize('origin', [
    'https://portal.example.edu.', 'https://@portal.example.edu',
    'https://portal.example.edu:0', 'https://portal.example.edu:bad',
    'https://portal.example.edu/path', 'https://portal.example.edu/?x=1',
    'https://portal.example.edu/#fragment', 'https://portal.example.edu\\evil',
    ' https://portal.example.edu', 'https://portal.example.edu\n',
    'https://portal.exa\tmple.edu',
    'https://portal%2eexample.edu', 'https://portal..example.edu',
])
def test_all_portal_origins_reject_ambiguous_authorities(field, origin):
    with pytest.raises(ValidationError):
        Settings(_env_file=None, secret_key='test-' + 'a' * 40, **{field: origin})


@pytest.mark.parametrize('field', ['public_origin', 'kitchen_public_origin', 'administration_public_origin'])
def test_all_portal_origins_normalize_case_default_port_and_root(field):
    settings = Settings(_env_file=None, secret_key='test-' + 'a' * 40,
                        **{field: 'https://PORTAL.EXAMPLE.EDU:443/'})
    assert getattr(settings, field) == 'https://portal.example.edu'


def test_empty_student_origin_cannot_fall_back_to_another_host():
    with pytest.raises(ValidationError):
        Settings(_env_file=None, secret_key='test-' + 'a' * 40, public_origin='')


def test_normalized_student_host_cannot_share_staff_cookie_host():
    with pytest.raises(ValidationError, match='distinct hostnames'):
        Settings(_env_file=None, secret_key='test-' + 'a' * 40,
                 public_origin='https://PORTAL.EXAMPLE.EDU:443/',
                 kitchen_public_origin='https://portal.example.edu:8443')


def test_unicode_and_ascii_domain_cannot_share_a_portal_cookie_host():
    with pytest.raises(ValidationError, match='distinct hostnames'):
        Settings(_env_file=None, secret_key='test-' + 'a' * 40,
                 public_origin='https://café.universidad.edu.mx',
                 kitchen_public_origin='https://xn--caf-dma.universidad.edu.mx')


def test_ipv6_equivalent_forms_cannot_share_a_portal_cookie_host():
    with pytest.raises(ValidationError, match='distinct hostnames'):
        Settings(_env_file=None, secret_key='test-' + 'a' * 40,
                 public_origin='http://[0:0:0:0:0:0:0:1]:8000',
                 kitchen_public_origin='http://[::1]:8001')
